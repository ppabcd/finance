import CryptoKit
import Foundation

/// Fresh credentials for one Mac: the private key never leaves the Keychain, the Worker only
/// gets the public key and a hash of the device token.
struct RelayKeys {
    let privateKey: Curve25519.KeyAgreement.PrivateKey
    let deviceToken: String

    static func generate() -> RelayKeys {
        let tokenBytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        return RelayKeys(privateKey: Curve25519.KeyAgreement.PrivateKey(), deviceToken: tokenBytes.base64EncodedString())
    }

    var publicKeyBase64: String {
        privateKey.publicKey.rawRepresentation.base64EncodedString()
    }

    var deviceTokenHash: String {
        SHA256.hash(data: Data(deviceToken.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Sets the relay up in the owner's Cloudflare account through the API, step by step.
struct RelayProvisioner {
    static let scriptName = "finance-relay"
    private static let durableObjectClass = "ReceiptInbox"
    private static let migrationTag = "v1"

    private let api: CloudflareAPI
    private let modules: [WorkerModule]

    init(apiToken: String, modules: [WorkerModule]) {
        self.api = CloudflareAPI(token: apiToken)
        self.modules = modules
    }

    func provision(
        _ request: RelaySetupRequest,
        onStep: @MainActor (CloudflareSetupStep) -> Void
    ) async throws -> RelayConfig {
        await onStep(.findZone)
        let zone = try await findZone(named: request.domain)
        await onStep(.checkEmailRouting)
        try await ensureEmailRouting(on: zone)
        await onStep(.deployWorker)
        let keys = RelayKeys.generate()
        let settings = RelayWorkerSettings(allowedSenders: request.allowedSenders, transactionSenders: [])
        try await deployWorker(in: zone.account.id, keys: keys, settings: settings)
        await onStep(.publishWorker)
        let workerURL = try await publishWorker(in: zone.account.id)
        await onStep(.routeAddress)
        try await routeAddress(request.relayAddress, in: zone)
        return RelayConfig(
            workerURL: workerURL,
            deviceToken: keys.deviceToken,
            privateKeyRaw: keys.privateKey.rawRepresentation,
            relayAddress: request.relayAddress
        )
    }

    /// Brings an existing relay's Worker up to this app's version. The address, routing rule,
    /// keys and stored receipts stay; only the code and the sender seeds are uploaded again.
    func update(
        _ config: RelayConfig,
        settings: RelayWorkerSettings,
        onStep: @MainActor (CloudflareSetupStep) -> Void
    ) async throws {
        guard let domain = config.domain else { throw RelaySetupError.relayNotSetUp }
        await onStep(.findZone)
        let zone = try await findZone(named: domain)
        await onStep(.deployWorker)
        let keys = RelayKeys(
            privateKey: try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: config.privateKeyRaw),
            deviceToken: config.deviceToken
        )
        try await deployWorker(in: zone.account.id, keys: keys, settings: settings)
    }

    private func findZone(named domain: String) async throws -> CloudflareZone {
        let zones = try await api.result(of: CloudflareRequest(path: "/zones?name=\(domain)"), as: [CloudflareZone].self)
        guard let zone = zones.first(where: { $0.name == domain }) else { throw RelaySetupError.zoneNotFound(domain) }
        _ = try CloudflareAPI.checkedID(zone.id)
        _ = try CloudflareAPI.checkedID(zone.account.id)
        return zone
    }

    /// Never switched on from here: turning on Email Routing rewrites MX records, which would
    /// cut off a domain that already receives mail elsewhere. The owner decides in the dashboard.
    private func ensureEmailRouting(on zone: CloudflareZone) async throws {
        let request = CloudflareRequest(path: "/zones/\(zone.id)/email/routing")
        guard try await api.result(of: request, as: EmailRoutingSettings.self).enabled else {
            let dashboard = URL(string: "https://dash.cloudflare.com/\(zone.account.id)/\(zone.name)/email/routing/overview")
            throw EmailRoutingDisabledError(domain: zone.name, dashboardURL: dashboard)
        }
    }

    private func deployWorker(in accountID: String, keys: RelayKeys, settings: RelayWorkerSettings) async throws {
        let metadata = WorkerMetadata(
            bindings: bindings(for: keys, settings: settings),
            migrations: try await isMigrated(in: accountID) ? nil : .init(
                newTag: Self.migrationTag, newSqliteClasses: [Self.durableObjectClass]
            )
        )
        var form = MultipartForm()
        form.parts.append(.init(
            name: "metadata", filename: nil, contentType: "application/json",
            body: try CloudflareAPI.encoder.encode(metadata)
        ))
        form.parts += modules.map {
            .init(name: $0.filename, filename: $0.filename, contentType: "application/javascript+module", body: $0.source)
        }
        let upload = CloudflareRequest(
            method: "PUT", path: "/accounts/\(accountID)/workers/scripts/\(Self.scriptName)",
            body: form.encoded(), contentType: form.contentType
        )
        _ = try await api.result(of: upload, as: IgnoredResult.self)
    }

    /// The sender bindings only seed the lists; later edits go straight to the Worker (see RelaySenders).
    private func bindings(for keys: RelayKeys, settings: RelayWorkerSettings) -> [WorkerMetadata.Binding] {
        [
            .init(type: "durable_object_namespace", name: "INBOX", className: Self.durableObjectClass),
            .init(type: "secret_text", name: "DEVICE_TOKEN_SHA256", text: keys.deviceTokenHash),
            .init(type: "plain_text", name: "RECIPIENT_PUBLIC_KEY", text: keys.publicKeyBase64),
            .init(type: "plain_text", name: "ALLOWED_SENDERS", text: settings.allowedSenders.joined(separator: ",")),
            .init(type: "plain_text", name: "TRANSACTION_SENDERS", text: settings.transactionSenders.joined(separator: ",")),
        ]
    }

    /// Re-running setup must not repeat the Durable Object migration Cloudflare already applied.
    private func isMigrated(in accountID: String) async throws -> Bool {
        let request = CloudflareRequest(path: "/accounts/\(accountID)/workers/scripts")
        let scripts = try await api.result(of: request, as: [WorkerScriptSummary].self)
        return scripts.first { $0.id == Self.scriptName }?.migrationTag == Self.migrationTag
    }

    private func publishWorker(in accountID: String) async throws -> URL {
        let subdomainPath = "/accounts/\(accountID)/workers/subdomain"
        let account = try await api.result(of: CloudflareRequest(path: subdomainPath), as: WorkersSubdomain.self)
        let enablePath = "/accounts/\(accountID)/workers/scripts/\(Self.scriptName)/subdomain"
        _ = try await api.result(of: try .json("POST", enablePath, ["enabled": true]), as: IgnoredResult.self)
        let subdomain = try CloudflareAPI.checkedSubdomain(account.subdomain)
        guard let url = URL(string: "https://\(Self.scriptName).\(subdomain).workers.dev") else {
            throw CloudflareAPIError(statusCode: 0, messages: ["Unexpected workers.dev subdomain."])
        }
        return url
    }

    private func routeAddress(_ address: String, in zone: CloudflareZone) async throws {
        let rulesPath = "/zones/\(zone.id)/email/routing/rules"
        let rule = EmailRoutingRule.sending(address, toWorker: Self.scriptName)
        let existing = try await api.result(of: CloudflareRequest(path: rulesPath), as: [EmailRoutingRuleSummary].self)
        let request = try existing.first { $0.routes(address) }
            .map { try CloudflareRequest.json("PUT", "\(rulesPath)/\($0.id)", rule) }
            ?? CloudflareRequest.json("POST", rulesPath, rule)
        _ = try await api.result(of: request, as: IgnoredResult.self)
    }
}

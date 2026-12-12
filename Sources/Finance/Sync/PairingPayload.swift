import CryptoKit
import Foundation

/// What the pairing QR code holds: `finance-pair:` and base64url JSON with everything a new device
/// needs, the receipt key and the sync key included. It never goes to the relay; only its one-time
/// code does, from the new device.
struct PairingPayload: Codable, Equatable {
    static let prefix = "finance-pair:"
    static let kindName = "finance-pairing"
    static let version = 1

    let kind: String
    let v: Int
    let worker: URL
    let address: String
    let code: String
    let receiptKey: String
    let syncKey: String

    /// The payload an already-paired device shows, for a code it just got from `POST /v1/pairings`.
    init(config: RelayConfig, code: String, syncKey: SymmetricKey) {
        kind = Self.kindName
        v = Self.version
        worker = config.workerURL
        address = config.relayAddress
        self.code = code
        receiptKey = config.privateKeyRaw.base64EncodedString()
        self.syncKey = syncKey.rawBytes.base64EncodedString()
    }

    /// Reads a scanned code.
    init(scanned text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(Self.prefix),
              let json = Data(base64URLEncoded: String(trimmed.dropFirst(Self.prefix.count))),
              let decoded = try? JSONDecoder().decode(PairingPayload.self, from: json),
              decoded.kind == Self.kindName, decoded.v == Self.version,
              decoded.receiptKeyBytes != nil, decoded.syncKeyBytes?.count == 32
        else { throw SyncError.invalidPairingCode }
        self = decoded
    }

    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(self)) ?? Data()
        return Self.prefix + json.base64URLEncoded
    }

    var receiptKeyBytes: Data? { Data(base64Encoded: receiptKey) }
    var syncKeyBytes: Data? { Data(base64Encoded: syncKey) }
}

/// Joins this device to the owner's relay with a scanned pairing code: registers a fresh device
/// token (the relay only gets its SHA-256), then keeps the relay config and the sync key in the
/// Keychain. Afterwards `LedgerSync.start()` runs the first, full sync.
struct DevicePairing {
    /// How this device introduces itself in the owner's device list.
    struct Device {
        let name: String
        /// "ios", "android" or "macos".
        let platform: String
    }

    var relayVault = RelayConfigVault()
    var syncKeys: SyncKeyStore = KeychainSyncKeyStore()
    var syncState: SyncStateStore = EncryptedFileSyncStateStore(file: EncryptedFileSyncStateStore.standardFile)
    var session = URLSession(configuration: .ephemeral)

    /// Returns the stored relay config.
    @discardableResult
    func join(with payload: PairingPayload, as device: Device) async throws -> RelayConfig {
        guard let receiptKey = payload.receiptKeyBytes, let syncKey = payload.syncKeyBytes else {
            throw SyncError.invalidPairingCode
        }
        let token = Self.newDeviceToken()
        let registration = DeviceRegistration(
            pairingCode: payload.code, name: device.name, platform: device.platform, tokenSha256: Self.sha256Hex(token)
        )
        _ = try await registration.register(at: payload.worker, session: session)
        let config = RelayConfig(workerURL: payload.worker, deviceToken: token, privateKeyRaw: receiptKey, relayAddress: payload.address)
        try relayVault.save(config)
        try syncKeys.save(SymmetricKey(data: syncKey))
        try syncState.deleteState()
        return config
    }

    /// 32 random bytes, base64url.
    static func newDeviceToken() -> String {
        SymmetricKey(size: .bits256).rawBytes.base64URLEncoded
    }

    static func sha256Hex(_ token: String) -> String {
        Data(SHA256.hash(data: Data(token.utf8))).lowercaseHex
    }
}

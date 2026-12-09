import Foundation

enum CloudflareSetupError: LocalizedError {
    case missingToken

    var errorDescription: String? {
        switch self {
        case .missingToken: "Paste a Cloudflare API token."
        }
    }
}

/// What the owner entered on the setup screen.
struct CloudflareSetupChoices {
    var apiToken = ""
    /// Keep the pasted token in the Keychain for a day (see KeptCloudflareToken).
    var keepsToken = false
    /// When a kept token is there, an empty field means "use it".
    var keptTokenExpiresAt: Date?
    var relay = RelaySetupRequest()
    /// The domain of the relay this Mac already has, if any. With one, the relay is only updated
    /// (new Worker code, same address, key and senders) unless the owner starts over.
    var configuredRelayDomain: String?
    var startsOver = false

    var updatesRelay: Bool {
        configuredRelayDomain != nil && !startsOver
    }

    var scope: CloudflareSetupScope {
        CloudflareSetupScope(domain: updatesRelay ? configuredRelayDomain ?? "" : relay.domain)
    }

    /// Everything is checked before the first API call, so a typo can't leave a half-done setup.
    func validated() throws -> ValidatedCloudflareSetup {
        let token = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw CloudflareSetupError.missingToken }
        return ValidatedCloudflareSetup(apiToken: token, relay: updatesRelay ? nil : try relay.validated())
    }
}

struct ValidatedCloudflareSetup {
    let apiToken: String
    /// Nil when an existing relay is only updated.
    let relay: RelaySetupRequest?

    var steps: [CloudflareSetupStep] {
        relay == nil ? [.findZone, .deployWorker] : CloudflareSetupStep.allCases
    }
}

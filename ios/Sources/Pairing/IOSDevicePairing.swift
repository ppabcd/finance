import Foundation

/// Turns the text of a Mac's pairing QR (`finance-pair:` + base64url JSON) into a paired iPhone:
/// registers this device with the relay, stores the RelayConfig and the sync key, then syncs.
/// The real implementation comes with the sync engine; PhoneObjects.make() picks which one is used.
protocol IOSDevicePairing {
    func pair(with pairingText: String) async throws
}

/// Until pairing lands: checks the text looks like a pairing code, then says pairing isn't ready.
struct PairingNotReady: IOSDevicePairing {
    func pair(with pairingText: String) async throws {
        guard PairingText.looksLikePairing(pairingText) else { throw PairingTextError.notAPairingCode }
        throw PairingTextError.notAvailableYet
    }
}

enum PairingText {
    static let prefix = "finance-pair:"

    static func looksLikePairing(_ text: String) -> Bool {
        trimmed(text).hasPrefix(prefix)
    }

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum PairingTextError: LocalizedError {
    case notAPairingCode
    case notAvailableYet

    var errorDescription: String? {
        switch self {
        case .notAPairingCode: "That isn't a Finance pairing code. It starts with \"finance-pair:\"."
        case .notAvailableYet: "Pairing isn't available in this version yet."
        }
    }
}

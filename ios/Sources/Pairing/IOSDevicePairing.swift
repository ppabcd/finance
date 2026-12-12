import Foundation

/// Turns the text of a Mac's pairing QR (`finance-pair:` + base64url JSON) into a paired iPhone:
/// registers this device with the relay, stores the RelayConfig and the sync key, then syncs.
/// PhoneDevicePairing (ios/Sources/Sync) is the implementation.
protocol IOSDevicePairing {
    func pair(with pairingText: String) async throws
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

    var errorDescription: String? {
        switch self {
        case .notAPairingCode: "That isn't a Finance pairing code. It starts with \"finance-pair:\"."
        }
    }
}

import Foundation

/// What the Worker pushes over the WebSocket: delivery metadata plus the sealed contents.
/// The outer fields aren't encrypted, so nothing here is trusted beyond routing the envelope.
struct RelayDelivery: Decodable {
    enum Kind: String, Decodable {
        case transaction
        case confirmation
    }

    let id: String
    let kind: Kind
    let receivedAt: Double
    let expiresAt: Double
    let envelope: SealedEnvelope
}

struct SealedEnvelope: Decodable {
    let version: Int
    let ephemeralPublicKey: String
    let nonce: String
    let ciphertext: String

    private enum CodingKeys: String, CodingKey {
        case version = "v"
        case ephemeralPublicKey = "epk"
        case nonce
        case ciphertext = "ct"
    }
}

enum RelayError: LocalizedError, Equatable {
    case malformedDelivery
    case unreadableDelivery
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .malformedDelivery: "The relay sent something that isn't a delivery."
        case .unreadableDelivery: "A delivery couldn't be decrypted with this Mac's key."
        case .notConfigured: "The relay isn't set up on this Mac."
        }
    }
}

import Foundation

/// Every message on the relay's WebSocket names its `kind`, read before anything else so kinds this
/// version doesn't know (or doesn't need, like `sync` without sync turned on) are passed over quietly.
enum RelayMessageKind: Equatable {
    case delivery
    case sync
    case unknown

    init(message: Data) {
        struct Header: Decodable {
            let kind: String
        }
        switch (try? JSONDecoder().decode(Header.self, from: message))?.kind {
        case RelayDelivery.Kind.transaction.rawValue?, RelayDelivery.Kind.confirmation.rawValue?: self = .delivery
        case "sync"?: self = .sync
        default: self = .unknown
        }
    }
}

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

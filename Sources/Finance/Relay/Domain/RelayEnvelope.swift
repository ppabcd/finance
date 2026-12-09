import Compression
import CryptoKit
import Foundation

/// Opens what the Worker's `sealForRecipient` sealed (worker/src/seal.js): X25519 with the sender's
/// ephemeral key, HKDF-SHA256 (salt = ephemeral key + our key), AES-256-GCM, then raw DEFLATE.
/// Both sides must stay in step. Each purpose has its own context, so a receipt can't pass as a
/// confirmation even if the unencrypted `kind` around it were changed.
enum RelayEnvelope {
    enum Purpose {
        case receipt
        case confirmation

        var context: Data {
            switch self {
            case .receipt: Data("finance receipt v1".utf8)
            case .confirmation: Data("finance confirmation v1".utf8)
            }
        }
    }

    static let version = 1
    /// The Worker seals at most 256 KB of email as JSON, where a control byte can grow to six
    /// (`\u0001`); anything inflating past this isn't from it.
    private static let maximumInflatedBytes = 2 * 1024 * 1024

    /// The inflated JSON of an envelope sealed for `purpose`.
    static func open(
        _ envelope: SealedEnvelope, as purpose: Purpose, with privateKey: Curve25519.KeyAgreement.PrivateKey
    ) throws -> Data {
        guard envelope.version == version,
              let ephemeralKey = Data(base64Encoded: envelope.ephemeralPublicKey),
              let nonce = Data(base64Encoded: envelope.nonce),
              let ciphertext = Data(base64Encoded: envelope.ciphertext)
        else { throw RelayError.malformedDelivery }
        let sealed = SealedBytes(ephemeralKey: ephemeralKey, box: nonce + ciphertext, context: purpose.context)
        return try inflate(try decrypt(sealed, privateKey: privateKey))
    }

    private struct SealedBytes {
        let ephemeralKey: Data
        let box: Data
        let context: Data
    }

    private static func decrypt(_ sealed: SealedBytes, privateKey: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
        do {
            let senderKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: sealed.ephemeralKey)
            let sharedSecret = try privateKey.sharedSecretFromKeyAgreement(with: senderKey)
            let messageKey = sharedSecret.hkdfDerivedSymmetricKey(
                using: SHA256.self,
                salt: sealed.ephemeralKey + privateKey.publicKey.rawRepresentation,
                sharedInfo: sealed.context,
                outputByteCount: 32
            )
            return try AES.GCM.open(AES.GCM.SealedBox(combined: sealed.box), using: messageKey, authenticating: sealed.context)
        } catch {
            throw RelayError.unreadableDelivery
        }
    }

    /// Raw DEFLATE (what the Worker's CompressionStream("deflate-raw") writes), into a bounded buffer.
    static func inflate(_ deflated: Data) throws -> Data {
        guard !deflated.isEmpty else { throw RelayError.malformedDelivery }
        var inflated = Data(count: maximumInflatedBytes)
        let written = inflated.withUnsafeMutableBytes { target in
            deflated.withUnsafeBytes { source in
                compression_decode_buffer(
                    target.bindMemory(to: UInt8.self).baseAddress!, maximumInflatedBytes,
                    source.bindMemory(to: UInt8.self).baseAddress!, deflated.count, nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0, written < maximumInflatedBytes else { throw RelayError.malformedDelivery }
        return inflated.prefix(written)
    }
}

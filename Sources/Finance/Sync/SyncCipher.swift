import Compression
import CryptoKit
import Foundation

/// Seals and opens sync records with the shared sync key. Two subkeys come from it with HKDF-SHA256
/// (no salt): one turns a record's logical name into its id (HMAC-SHA256, lowercase hex), the other
/// seals the record as AES-256-GCM over its raw-DEFLATEd JSON. The id is the AAD, so a record can't
/// be moved to another id. Android has to do exactly the same.
struct SyncCipher {
    private static let nameKeyContext = Data("finance sync names v1".utf8)
    private static let sealKeyContext = Data("finance sync records v1".utf8)
    private static let aadPrefix = "finance sync record v1|"

    private let nameKey: SymmetricKey
    private let sealKey: SymmetricKey

    init(syncKey: SymmetricKey) {
        nameKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: syncKey, info: Self.nameKeyContext, outputByteCount: 32)
        sealKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: syncKey, info: Self.sealKeyContext, outputByteCount: 32)
    }

    func recordID(forName name: String) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: Data(name.utf8), using: nameKey)).lowercaseHex
    }

    /// The record's id and its sealed value, base64.
    func seal(_ record: SyncRecord) throws -> (id: String, value: String) {
        let id = recordID(forName: record.name)
        let deflated = try SyncCompression.deflate(JSONEncoder().encode(record))
        let sealed = try AES.GCM.seal(deflated, using: sealKey, authenticating: Self.aad(for: id))
        guard let combined = sealed.combined else { throw SyncError.unreadableRecord }
        return (id, combined.base64EncodedString())
    }

    /// Opens a value stored under `id`, and checks that the name inside belongs to that id.
    func open(_ value: String, id: String) throws -> SyncRecord {
        guard let combined = Data(base64Encoded: value) else { throw SyncError.unreadableRecord }
        let record: SyncRecord
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let deflated = try AES.GCM.open(box, using: sealKey, authenticating: Self.aad(for: id))
            record = try JSONDecoder().decode(SyncRecord.self, from: SyncCompression.inflate(deflated))
        } catch {
            throw SyncError.unreadableRecord
        }
        guard recordID(forName: record.name) == id else { throw SyncError.unreadableRecord }
        return record
    }

    private static func aad(for id: String) -> Data {
        Data((aadPrefix + id).utf8)
    }
}

/// Raw DEFLATE (COMPRESSION_ZLIB), as the relay's envelopes use, with a bounded inflate.
enum SyncCompression {
    static let maximumInflatedBytes = 8 * 1024 * 1024

    static func deflate(_ plain: Data) throws -> Data {
        let capacity = plain.count + plain.count / 8 + 1024
        var deflated = Data(count: capacity)
        let written = deflated.withUnsafeMutableBytes { target in
            plain.withUnsafeBytes { source in
                compression_encode_buffer(
                    target.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    source.bindMemory(to: UInt8.self).baseAddress!, plain.count, nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0 else { throw SyncError.unreadableRecord }
        return deflated.prefix(written)
    }

    static func inflate(_ deflated: Data) throws -> Data {
        guard !deflated.isEmpty else { throw SyncError.unreadableRecord }
        var inflated = Data(count: maximumInflatedBytes)
        let written = inflated.withUnsafeMutableBytes { target in
            deflated.withUnsafeBytes { source in
                compression_decode_buffer(
                    target.bindMemory(to: UInt8.self).baseAddress!, maximumInflatedBytes,
                    source.bindMemory(to: UInt8.self).baseAddress!, deflated.count, nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0, written < maximumInflatedBytes else { throw SyncError.unreadableRecord }
        return inflated.prefix(written)
    }
}

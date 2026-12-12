import CryptoKit
import Foundation

/// Where the sync key lives. All of the owner's devices share this one key: the first device that
/// turns sync on creates it, the others only ever get it from the pairing QR code.
protocol SyncKeyStore {
    func existingKey() throws -> SymmetricKey?
    func save(_ key: SymmetricKey) throws
}

/// The sync key in its own Keychain item, like the ledger key.
struct KeychainSyncKeyStore: SyncKeyStore {
    var item = KeychainItem(service: "id.rezajuliandri.finance.sync", account: "key")

    func existingKey() throws -> SymmetricKey? {
        try item.load().map { SymmetricKey(data: $0) }
    }

    func save(_ key: SymmetricKey) throws {
        try item.save(key.rawBytes)
    }
}

extension SymmetricKey {
    /// The key's bytes, e.g. to put the sync key into a pairing code.
    var rawBytes: Data {
        withUnsafeBytes { Data($0) }
    }
}

extension Data {
    var lowercaseHex: String {
        map { String(format: "%02x", $0) }.joined()
    }

    /// Base64 with the URL-safe alphabet and no padding.
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Reads base64url, with or without padding.
    init?(base64URLEncoded text: String) {
        var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
        self.init(base64Encoded: standard)
    }
}

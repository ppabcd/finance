import CryptoKit
import Foundation

/// One stored receipt: what arrived, kept so it can be read again when a template improves, and
/// what was read from it (nil when no template could read it yet).
struct LedgerEntry: Codable, Equatable, Identifiable {
    /// The relay delivery's id, so a delivery that arrives twice is stored once.
    let id: String
    let receipt: SealedReceipt
    var transaction: Transaction?
    var marking: OwnTransferMarking?
    /// The bank the owner said the money went to, when the receipt doesn't say.
    var ownBank: String?
    /// What the money was for (Food, Transport, ...), set by the owner or the assistant.
    var category: String?
    /// The assistant read this receipt and found no transaction in it, so it isn't sent again on its own.
    var assistantFoundNothing: Bool?
}

/// Everything in the ledger file: the receipts, and the owner's accounts at other banks.
struct LedgerContents: Codable, Equatable {
    var entries: [LedgerEntry] = []
    var ownAccounts: [OwnAccount] = []
    /// The owner's categories, in their order; nil until they change the starting list.
    var customCategories: [String]?
}

protocol TransactionVault {
    func loadContents() throws -> LedgerContents
    func saveContents(_ contents: LedgerContents) throws
}

/// Transactions live in one file sealed with AES-256-GCM under a key that stays in the Keychain,
/// so the file alone (a backup, another account on this Mac) reveals nothing.
struct EncryptedFileTransactionVault: TransactionVault {
    private static let context = Data("finance ledger v1".utf8)

    let file: URL
    var keys: LedgerKeyStore = KeychainLedgerKeyStore()

    static var standardFile: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "Finance/ledger.sealed")
    }

    func loadContents() throws -> LedgerContents {
        guard FileManager.default.fileExists(atPath: file.path) else { return LedgerContents() }
        guard let key = try keys.existingKey() else { throw TransactionVaultError.keyMissing }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        let plaintext = try AES.GCM.open(box, using: key, authenticating: Self.context)
        return try JSONDecoder().decode(LedgerContents.self, from: plaintext)
    }

    func saveContents(_ contents: LedgerContents) throws {
        let key = try keys.existingKey() ?? keys.newKey()
        let sealed = try AES.GCM.seal(JSONEncoder().encode(contents), using: key, authenticating: Self.context)
        guard let combined = sealed.combined else { throw TransactionVaultError.sealingFailed }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try combined.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

protocol LedgerKeyStore {
    func existingKey() throws -> SymmetricKey?
    func newKey() throws -> SymmetricKey
}

/// A 256-bit key in one Keychain item: the ledger's by default, the assistant's with its own item.
struct KeychainLedgerKeyStore: LedgerKeyStore {
    var item = KeychainItem(service: "id.rezajuliandri.finance.ledger", account: "ledger-key")

    func existingKey() throws -> SymmetricKey? {
        try item.load().map { SymmetricKey(data: $0) }
    }

    func newKey() throws -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        try item.save(key.withUnsafeBytes { Data($0) })
        return key
    }
}

enum TransactionVaultError: LocalizedError {
    case keyMissing
    case sealingFailed

    var errorDescription: String? {
        switch self {
        case .keyMissing: "The ledger file exists but its key is gone from the Keychain."
        case .sealingFailed: "Transactions couldn't be encrypted."
        }
    }
}

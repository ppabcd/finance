import CryptoKit
import Foundation

/// What this device last agreed on with the relay: the newest seq it pulled, and for every record
/// it knows, the seq and body it last saw there (nil for a deleted record). A merge uses the body
/// as the common base, and a push sends it as the change's `base` seq.
struct SyncState: Codable, Equatable {
    var latest = 0
    var records: [String: SyncedRecord] = [:]

    /// The logical name of a record id this device has seen.
    func name(forID id: String) -> String? {
        records.first { $0.value.id == id }?.key
    }
}

struct SyncedRecord: Codable, Equatable {
    let id: String
    let seq: Int
    let body: SyncRecord?
}

protocol SyncStateStore {
    func loadState() throws -> SyncState
    func saveState(_ state: SyncState) throws
    func deleteState() throws
}

/// The sync state in its own file next to the ledger (`sync.sealed`), sealed like the ledger with
/// the ledger's key: the bodies in it are ledger contents.
struct EncryptedFileSyncStateStore: SyncStateStore {
    private static let context = Data("finance sync state v1".utf8)

    let file: URL
    var keys: LedgerKeyStore = KeychainLedgerKeyStore()

    static var standardFile: URL {
        EncryptedFileTransactionVault.standardFile.deletingLastPathComponent().appending(path: "sync.sealed")
    }

    func loadState() throws -> SyncState {
        guard FileManager.default.fileExists(atPath: file.path) else { return SyncState() }
        guard let key = try keys.existingKey() else { throw TransactionVaultError.keyMissing }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        let plaintext = try AES.GCM.open(box, using: key, authenticating: Self.context)
        return try JSONDecoder().decode(SyncState.self, from: plaintext)
    }

    func saveState(_ state: SyncState) throws {
        let key = try keys.existingKey() ?? keys.newKey()
        let sealed = try AES.GCM.seal(JSONEncoder().encode(state), using: key, authenticating: Self.context)
        guard let combined = sealed.combined else { throw TransactionVaultError.sealingFailed }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try combined.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func deleteState() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }
}

enum SyncError: LocalizedError, Equatable {
    case unreadableRecord
    case notTurnedOn
    case pairingRejected
    case tooManyDevices
    case invalidPairingCode
    case stillConflicting

    var errorDescription: String? {
        switch self {
        case .unreadableRecord: "A synced record couldn't be decrypted with this device's sync key."
        case .notTurnedOn: "Sync isn't turned on on this device."
        case .pairingRejected: "The pairing code was not accepted. It may have expired or been used already."
        case .tooManyDevices: "The relay already has as many devices as it allows. Remove one first."
        case .invalidPairingCode: "This isn't a Finance pairing code."
        case .stillConflicting: "Other devices kept changing the same records; sync will try again."
        }
    }
}

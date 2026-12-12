import Foundation

/// The ledger on iPhone: the same sealed file and Keychain key as on the Mac, in Application
/// Support. The folder is created with complete file protection (the entitlement makes that the
/// default for every file too), so the sealed file can't even be read while the iPhone is locked.
enum PhoneLedgerStorage {
    static func vault() -> TransactionVault {
        protectFolder(of: EncryptedFileTransactionVault.standardFile)
        return EncryptedFileTransactionVault(file: EncryptedFileTransactionVault.standardFile)
    }

    /// Removes this iPhone's ledger and its key, e.g. when the owner unpairs and erases it.
    static func erase() throws {
        let file = EncryptedFileTransactionVault.standardFile
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        try KeychainLedgerKeyStore().item.delete()
    }

    private static func protectFolder(of file: URL) {
        let folder = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete]
            )
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: folder.path)
        } catch {
            NSLog("Couldn't protect the ledger folder: \(error.localizedDescription)")
        }
    }
}

#if DEBUG
import CryptoKit
import Foundation

/// `swift run Finance --simulate-receipt <file.receipt.json>`: records a fixture as if the
/// relay had just delivered it, to try the app without a real bank email. Debug builds only,
/// and into a throwaway ledger (temporary file, key in memory), never the owner's real one.
enum ReceiptSimulation {
    private static let flag = "--simulate-receipt"

    static func requestedFiles(in arguments: [String]) -> [URL] {
        arguments.indices.dropLast()
            .filter { arguments[$0] == flag }
            .map { URL(fileURLWithPath: arguments[$0 + 1]) }
    }

    static func sandboxVault() -> TransactionVault {
        let file = FileManager.default.temporaryDirectory.appending(path: "finance-simulated-\(UUID().uuidString).sealed")
        return EncryptedFileTransactionVault(file: file, keys: MemoryLedgerKeyStore())
    }

    @MainActor
    static func deliver(_ files: [URL], to ledger: TransactionLedger) {
        for file in files {
            do {
                var receipt = try JSONDecoder().decode(SealedReceipt.self, from: Data(contentsOf: file))
                receipt.receivedAt = Date().timeIntervalSince1970 * 1000
                let isNew = try ledger.record(receipt, deliveryID: "simulated-\(UUID().uuidString)")
                NSLog("Simulated receipt \(file.lastPathComponent): \(isNew ? "recorded" : "already stored")")
            } catch {
                NSLog("Simulated receipt \(file.lastPathComponent) failed: \(error.localizedDescription)")
            }
        }
    }
}
private final class MemoryLedgerKeyStore: LedgerKeyStore {
    private var key: SymmetricKey?

    func existingKey() throws -> SymmetricKey? { key }

    func newKey() throws -> SymmetricKey {
        let created = SymmetricKey(size: .bits256)
        key = created
        return created
    }
}
#endif

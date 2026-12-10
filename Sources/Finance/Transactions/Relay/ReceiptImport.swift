import AppKit
import Foundation

/// Receipts from before the relay was set up: the file tools/receipts_from_eml.mjs writes from
/// downloaded bank emails, after the relay's own sender checks. Recorded like relay deliveries, so
/// one already stored (same email, or same bank reference and amount) is not added twice.
struct ReceiptImportFile: Decodable {
    struct Item: Decodable {
        let id: String
        let receipt: SealedReceipt
    }

    let kind: String
    let receipts: [Item]

    static func read(_ contents: Data) throws -> ReceiptImportFile {
        let file = try JSONDecoder().decode(ReceiptImportFile.self, from: contents)
        guard file.kind == "finance-receipts" else { throw CocoaError(.fileReadCorruptFile) }
        return file
    }
}

struct ReceiptImportOutcome: Equatable {
    var added = 0
    var alreadyStored = 0
}

@MainActor
enum ReceiptImport {
    static func record(_ file: ReceiptImportFile, in ledger: TransactionLedger) throws -> ReceiptImportOutcome {
        var outcome = ReceiptImportOutcome()
        for item in file.receipts {
            if try ledger.record(item.receipt, deliveryID: "import-\(item.id)") {
                outcome.added += 1
            } else {
                outcome.alreadyStored += 1
            }
        }
        return outcome
    }

    /// Asks for the file, unlocks when needed, records it and says how it went.
    static func chooseAndRecord(ledger: TransactionLedger, lock: AppLock) async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose the file tools/receipts_from_eml.mjs wrote. Delete it afterwards: it isn't encrypted."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if lock.isLocked { await lock.unlock(reason: "import receipts into your ledger") }
        guard !lock.isLocked else { return }
        let alert = NSAlert()
        do {
            let outcome = try record(ReceiptImportFile.read(Data(contentsOf: url)), in: ledger)
            alert.messageText = "Imported \(outcome.added) receipts"
            alert.informativeText = "\(outcome.alreadyStored) were already in your ledger. You can delete the file now."
        } catch {
            alert.messageText = "Couldn't import that file"
            alert.informativeText = error.localizedDescription
        }
        alert.runModal()
    }
}

import CryptoKit
import XCTest
@testable import Finance

@MainActor
final class OwnTransferTests: XCTestCase {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "templates/id/blu/fixtures")

    func testAMarkedTransferNamesTheBankAndSurvivesRereading() throws {
        let ledger = try ledgerWith(["transfer-out-bifast", "qris"])
        let transfer = try XCTUnwrap(ledger.entries.first { $0.transaction?.kind == .transferOut })
        XCTAssertFalse(transfer.isOwnTransfer)

        try ledger.markOwnTransfer(transfer, toBank: nil)
        XCTAssertEqual(entry(transfer.id, in: ledger)?.ownTransferBank, "BCA", "the receipt's bank")
        try ledger.markOwnTransfer(transfer, toBank: "Bank Jago")
        try ledger.rereadAll()
        XCTAssertTrue(entry(transfer.id, in: ledger)?.isOwnTransfer == true)
        XCTAssertEqual(entry(transfer.id, in: ledger)?.ownTransferBank, "Bank Jago")

        try ledger.unmarkOwnTransfer(transfer)
        XCTAssertFalse(entry(transfer.id, in: ledger)?.isOwnTransfer == true)
    }

    func testARememberedAccountMarksLaterTransfersButNotPurchases() throws {
        let ledger = try ledgerWith(["transfer-out-bifast"])
        let transfer = try XCTUnwrap(ledger.entries.first)
        try ledger.rememberOwnAccount(of: transfer)
        XCTAssertEqual(ledger.ownAccounts.first?.label, "BCA SITI CONTOH •••• 1122")

        try ledger.delete(transfer)
        try ledger.record(try receipt("transfer-out-bifast"), deliveryID: "again")
        try ledger.record(try receipt("qris"), deliveryID: "shop")
        XCTAssertEqual(ledger.entries.first { $0.id == "again" }?.marking, .byAccount)
        XCTAssertFalse(ledger.entries.first { $0.id == "shop" }?.isOwnTransfer == true)

        try ledger.forgetOwnAccount(try XCTUnwrap(ledger.ownAccounts.first))
        XCTAssertNil(ledger.entries.first { $0.id == "again" }?.marking)
    }

    func testTheLedgerIsSealedUnderFinancesOwnContext() throws {
        let keys = FixedKey()
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).sealed")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let contents = LedgerContents(entries: [LedgerEntry(id: "a", receipt: try receipt("qris"), transaction: nil)])
        try EncryptedFileTransactionVault(file: file, keys: keys).saveContents(contents)

        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        XCTAssertNoThrow(try AES.GCM.open(box, using: keys.key, authenticating: Data("finance ledger v1".utf8)))
        XCTAssertThrowsError(try AES.GCM.open(box, using: keys.key, authenticating: Data("other ledger v1".utf8)))
        XCTAssertEqual(try EncryptedFileTransactionVault(file: file, keys: keys).loadContents(), contents)
    }

    private func ledgerWith(_ names: [String]) throws -> TransactionLedger {
        let templates = TemplateLibrary.templates(in: Self.fixtures.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
        let ledger = TransactionLedger(vault: ReceiptSimulation.sandboxVault(), makeReader: {
            TransactionReader(extractors: templates.map(TemplateExtractor.init(template:)))
        })
        ledger.reload()
        for name in names { try ledger.record(try receipt(name), deliveryID: name) }
        return ledger
    }

    private func receipt(_ name: String) throws -> SealedReceipt {
        try JSONDecoder().decode(SealedReceipt.self, from: Data(contentsOf: Self.fixtures.appending(path: "\(name).receipt.json")))
    }

    private func entry(_ id: String, in ledger: TransactionLedger) -> LedgerEntry? {
        ledger.entries.first { $0.id == id }
    }
}

private struct FixedKey: LedgerKeyStore {
    let key = SymmetricKey(size: .bits256)

    func existingKey() throws -> SymmetricKey? { key }
    func newKey() throws -> SymmetricKey { key }
}

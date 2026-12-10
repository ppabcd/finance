import CryptoKit
import XCTest
@testable import Finance

@MainActor
final class TransactionLedgerTests: XCTestCase {
    private static let templatesFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "templates")

    func testRecordsAReceiptOnceAndKeepsItSealedOnDisk() throws {
        let file = temporaryFile()
        let vault = EncryptedFileTransactionVault(file: file, keys: MemoryKeyStore())
        let ledger = makeLedger(vault: vault)
        let receipt = try fixtureReceipt("qris")

        XCTAssertTrue(try ledger.record(receipt, deliveryID: "a"))
        XCTAssertFalse(try ledger.record(receipt, deliveryID: "a"))
        XCTAssertFalse(try ledger.record(receipt, deliveryID: "b"), "the same bank reference arriving again")

        let stored = try vault.loadContents().entries
        XCTAssertEqual(stored.map(\.id), ["a"])
        XCTAssertEqual(stored.first?.transaction?.source, "id.blu/qris")
        let onDisk = try Data(contentsOf: file)
        XCTAssertNil(onDisk.range(of: Data(receipt.subject.utf8)), "the file must not hold readable text")
    }

    func testImportedReceiptsAreRecordedOnce() throws {
        let vault = EncryptedFileTransactionVault(file: temporaryFile(), keys: MemoryKeyStore())
        let ledger = makeLedger(vault: vault)
        try ledger.record(try fixtureReceipt("qris"), deliveryID: "from-the-relay")
        let receipts = try ["qris", "refund"].map { name -> String in
            let receipt = try String(decoding: JSONEncoder().encode(fixtureReceipt(name)), as: UTF8.self)
            return #"{"id":"\#(name)","receipt":\#(receipt)}"#
        }
        let file = try ReceiptImportFile.read(Data(#"{"kind":"finance-receipts","version":1,"receipts":[\#(receipts.joined(separator: ","))]}"#.utf8))

        XCTAssertEqual(try ReceiptImport.record(file, in: ledger), ReceiptImportOutcome(added: 1, alreadyStored: 1))
        XCTAssertEqual(try ReceiptImport.record(file, in: ledger), ReceiptImportOutcome(added: 0, alreadyStored: 2))
        XCTAssertThrowsError(try ReceiptImportFile.read(Data(#"{"kind":"other","receipts":[]}"#.utf8)))
    }

    func testAFileWhoseKeyIsGoneIsNotOverwritten() throws {
        let file = temporaryFile()
        try EncryptedFileTransactionVault(file: file, keys: MemoryKeyStore()).saveContents(LedgerContents())
        let orphan = EncryptedFileTransactionVault(file: file, keys: MemoryKeyStore())
        XCTAssertThrowsError(try orphan.loadContents())
        XCTAssertThrowsError(try makeLedger(vault: orphan).record(try fixtureReceipt("qris"), deliveryID: "a"))
    }

    func testUnreadReceiptsAreKeptAndReadAgainLater() throws {
        let vault = EncryptedFileTransactionVault(file: temporaryFile(), keys: MemoryKeyStore())
        let empty = TransactionLedger(vault: vault, makeReader: { TransactionReader(extractors: []) })
        try empty.record(try fixtureReceipt("refund"), deliveryID: "r")
        XCTAssertNil(try vault.loadContents().entries.first?.transaction)

        let ledger = makeLedger(vault: vault)
        ledger.reload()
        try ledger.rereadAll()
        XCTAssertEqual(ledger.entries.first?.transaction?.kind, .refund)
    }

    func testChosenBanksBecomeTheSenderListAndTheGmailFilter() {
        let sources = TransactionSources.available(from: TemplateLibrary.templates(in: Self.templatesFolder))
        let blu = sources.first { $0.id == "id/blu" }
        XCTAssertEqual(blu?.senders, ["receipts@blubybcadigital.id"])

        let senders = TransactionSources.senders(of: sources, chosen: ["id/blu"])
        XCTAssertEqual(TransactionSources.chosen(sources, relayList: senders.map { $0.uppercased() }), ["id/blu"])
        let filter = TransactionSources.gmailFilter(senders: senders, address: "transaction@example.com")
        let file = GmailFilterFile.contents(for: filter)
        XCTAssertTrue(file.contains("value='from:(receipts@blubybcadigital.id)'"))
        XCTAssertTrue(file.contains("name='forwardTo' value='transaction@example.com'"))
    }

    func testTheRelayDomainComesFromItsAddress() {
        let config = RelayConfig(
            workerURL: URL(string: "https://relay.example.workers.dev")!, deviceToken: "t",
            privateKeyRaw: Data(), relayAddress: "transaction@example.com"
        )
        XCTAssertEqual(config.domain, "example.com")
    }

    func testTheLedgerStaysLoadedWhileAnyViewShowsIt() throws {
        let ledger = makeLedger(vault: EncryptedFileTransactionVault(file: temporaryFile(), keys: MemoryKeyStore()))
        try ledger.record(try fixtureReceipt("qris"), deliveryID: "a")
        ledger.beginShowing()
        ledger.beginShowing()
        ledger.endShowing()
        XCTAssertEqual(ledger.entries.count, 1, "the window still shows it")
        ledger.endShowing()
        XCTAssertTrue(ledger.entries.isEmpty)
    }

    private func makeLedger(vault: TransactionVault) -> TransactionLedger {
        let templates = TemplateLibrary.templates(in: Self.templatesFolder)
        return TransactionLedger(vault: vault, makeReader: {
            TransactionReader(extractors: templates.map(TemplateExtractor.init(template:)))
        })
    }

    private func fixtureReceipt(_ name: String) throws -> SealedReceipt {
        let file = Self.templatesFolder.appending(path: "id/blu/fixtures/\(name).receipt.json")
        return try JSONDecoder().decode(SealedReceipt.self, from: Data(contentsOf: file))
    }

    private func temporaryFile() -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appending(path: "transactions.sealed")
    }
}

private final class MemoryKeyStore: LedgerKeyStore {
    private var key: SymmetricKey?

    func existingKey() throws -> SymmetricKey? { key }

    func newKey() throws -> SymmetricKey {
        let created = SymmetricKey(size: .bits256)
        key = created
        return created
    }
}

final class ReceiptSimulationTests: XCTestCase {
    func testReadsEveryRequestedFile() {
        let arguments = ["app", "--simulate-receipt", "a.json", "--other", "--simulate-receipt", "b.json", "--simulate-receipt"]
        XCTAssertEqual(ReceiptSimulation.requestedFiles(in: arguments).map(\.lastPathComponent), ["a.json", "b.json"])
    }
}

@MainActor
final class BankNamesTests: XCTestCase {
    func testTheTemplateNamesTheBankAndTheSenderIsTheFallback() {
        let read = Transaction(kind: .expense, amount: Money(amount: 1, currency: "IDR"), occurredAt: Date(), source: "id.bca/qris")
        let receipt = SealedReceipt(from: "bca@bca.co.id", domain: "bca.co.id", subject: "s", date: "d")
        let names = ["id.bca": "BCA (myBCA)"]
        XCTAssertEqual(BankNames.name(of: LedgerEntry(id: "a", receipt: receipt, transaction: read), templates: names), "BCA (myBCA)")
        XCTAssertEqual(BankNames.name(of: LedgerEntry(id: "b", receipt: receipt, transaction: nil), templates: names), "bca.co.id")
    }
}

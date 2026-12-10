import XCTest
@testable import Finance

final class AssistantModelTests: XCTestCase {
    func testJSONValuesRoundTripAndAnswersAreFoundInProse() throws {
        let value: JSONValue = ["b": [1, "two", true, .null], "a": ["nested": 2.5]]
        XCTAssertEqual(try JSONValue.parse(value.encodedText), value)
        XCTAssertEqual(value.encodedText, #"{"a":{"nested":2.5},"b":[1,"two",true,null]}"#)
        let answer = "Sure:\n```json\n{\"x\": \"Food & Drink\"}\n```"
        XCTAssertEqual(JSONValue.firstObject(in: answer), ["x": "Food & Drink"])
        XCTAssertNil(JSONValue.firstObject(in: "no json here"))
    }

    func testLongNumbersKeepOnlyTheirLastFourDigits() {
        XCTAssertEqual(SensitiveText.masked("Rek 1234567890 a.n. X"), "Rek ••••7890 a.n. X")
        XCTAssertEqual(SensitiveText.masked("Card 4111 1111 1111 1234"), "Card ••••1234")
        XCTAssertEqual(SensitiveText.masked("Rp1.250.000 on 2026-12-01 10:30"), "Rp1.250.000 on 2026-12-01 10:30")
        XCTAssertEqual(SensitiveText.masked("0812-3456-7890"), "••••7890")
    }

    func testCategoriesCanBeAddedRenamedRemovedAndReordered() throws {
        var contents = LedgerContents(entries: [entry("a", category: "Transport"), entry("b", category: "Groceries")])
        XCTAssertEqual(contents.categoryNames, SpendingCategory.defaults)

        try contents.addCategory("  Kopi ")
        XCTAssertEqual(contents.categoryNames.last, "Kopi")
        XCTAssertThrowsError(try contents.addCategory("kopi")) { XCTAssertEqual($0 as? CategoryError, .duplicate("Kopi")) }
        XCTAssertThrowsError(try contents.addCategory("   ")) { XCTAssertEqual($0 as? CategoryError, .empty) }

        try contents.renameCategory("Transport", to: "Ojek & Bus")
        XCTAssertEqual(contents.entries[0].category, "Ojek & Bus")
        XCTAssertTrue(contents.categoryNames.contains("Ojek & Bus"))
        XCTAssertNoThrow(try contents.renameCategory("Kopi", to: "KOPI"), "changing only the case of itself")

        contents.removeCategory("Groceries")
        XCTAssertNil(contents.entries[1].category)
        XCTAssertFalse(contents.categoryNames.contains("Groceries"))

        contents.moveCategories(fromOffsets: IndexSet(integer: contents.categoryNames.count - 1), toOffset: 0)
        XCTAssertEqual(contents.categoryNames.first, "KOPI")
        contents.resetCategories()
        XCTAssertEqual(contents.categoryNames, SpendingCategory.defaults)
        XCTAssertNil(contents.entries[0].category, "Ojek & Bus isn't on the starting list")
    }

    func testAReceiptReadingBecomesATransactionMarkedForReview() throws {
        let reading: JSONValue = [
            "is_transaction": true, "kind": "expense", "amount": 125000, "currency": "idr",
            "occurred_at": "2026-12-01T10:30:00+07:00", "counterparty": "Kedai Kopi", "channel": "QRIS",
        ]
        let transaction = try XCTUnwrap(ReceiptReading(reading, receipt: receipt(), provider: "DeepSeek · deepseek-chat").transaction)
        XCTAssertEqual(transaction.amount, Money(amount: 125000, currency: "IDR"))
        XCTAssertEqual(transaction.kind, .expense)
        XCTAssertTrue(transaction.needsReview)
        XCTAssertTrue(transaction.isAssistantReading)
        XCTAssertEqual(transaction.occurredAt, ISO8601DateFormatter().date(from: "2026-12-01T03:30:00Z"))

        XCTAssertNil(ReceiptReading(["is_transaction": false], receipt: receipt(), provider: "x").transaction)
        XCTAssertNil(ReceiptReading(["kind": "gift", "amount": 5], receipt: receipt(), provider: "x").transaction)
        XCTAssertNil(ReceiptReading(["kind": "income", "amount": -5], receipt: receipt(), provider: "x").transaction)
    }

    func testTheModelSeesNoAccountDigitsOrReferences() throws {
        var transaction = Transaction(
            kind: .transferOut, amount: Money(amount: 50000, currency: "IDR"), occurredAt: Date(timeIntervalSince1970: 0),
            source: "id.blu/transfer"
        )
        transaction.counterparty = "BUDI 1234567890"
        transaction.instrument = "9876"
        transaction.reference = "REF-SECRET-1"
        let month = DateInterval(start: Date(timeIntervalSince1970: -86400), duration: 3 * 86400)
        let report = LedgerReport(entries: [LedgerEntry(id: "e", receipt: receipt(), transaction: transaction)], month: month)
        XCTAssertNotNil(report.rows.first?["bank"]?.stringValue)
        let text = JSONValue.array(report.rows).encodedText + report.summary.encodedText
        XCTAssertFalse(text.contains("1234567890"))
        XCTAssertFalse(text.contains("9876"))
        XCTAssertFalse(text.contains("REF-SECRET"))
        XCTAssertTrue(text.contains("BUDI ••••7890"))
    }

    func testMonthKeysAndEndpoints() {
        let month = MonthKey.month(for: "2026-12")
        XCTAssertEqual(month.map { MonthKey.key(for: $0) }, "2026-12")
        XCTAssertNil(MonthKey.month(for: "2026-13"))
        XCTAssertTrue(Endpoint.isAllowed(URL(string: "https://api.deepseek.com/v1")!))
        XCTAssertTrue(Endpoint.isAllowed(URL(string: "http://localhost:11434/v1")!))
        XCTAssertFalse(Endpoint.isAllowed(URL(string: "http://example.com/v1")!))
        XCTAssertEqual(KeyValueLines.pairs(from: "A=1\nAuthorization: Bearer x\nbad", separator: "="), ["A": "1"])
        XCTAssertEqual(KeyValueLines.pairs(from: "Authorization: Bearer x", separator: ":"), ["Authorization": "Bearer x"])
    }

    func testTheAssistantFileIsSealed() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/assistant.sealed")
        addTeardownBlock { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let vault = AssistantVault(file: file, keys: TestKeyStore())
        var contents = AssistantContents()
        contents.settings.mcpServers = [MCPServerConfig(name: "github", environment: ["TOKEN": "secret-token-value"])]
        try vault.saveContents(contents)
        XCTAssertNil(try Data(contentsOf: file).range(of: Data("secret-token-value".utf8)))
        XCTAssertEqual(try vault.loadContents(), contents)
    }

    private func entry(_ id: String, category: String) -> LedgerEntry {
        LedgerEntry(id: id, receipt: receipt(), transaction: nil, category: category)
    }

    private func receipt() -> SealedReceipt {
        SealedReceipt(from: "bank@example.com", domain: "example.com", subject: "Receipt", date: "", nodes: [], receivedAt: 0)
    }
}

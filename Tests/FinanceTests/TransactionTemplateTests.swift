import XCTest
@testable import Finance

/// Every template under templates/ against its fixtures: masked receipts (*.eml) reduced by the
/// Worker's own code into *.receipt.json (tools/compact_fixtures.mjs), read here, and compared with
/// what a person checked by hand (*.expected.json).
final class TransactionTemplateTests: XCTestCase {
    private static let templatesFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "templates")

    private struct Expected: Decodable {
        let source: String
        let kind: String
        let amount: String
        let currency: String
        let occurredAt: String
        var channel: String?
        var reference: String?
        var counterparty: String?
        var instrument: String?
        let extras: [String: String]
    }

    func testEveryFixtureReadsAsExpected() throws {
        let reader = TransactionReader(extractors: templates().map(TemplateExtractor.init(template:)))
        let fixtures = try receiptFiles()
        XCTAssertFalse(fixtures.isEmpty)
        for receiptFile in fixtures {
            let name = receiptFile.lastPathComponent
            let transaction = try XCTUnwrap(reader.transaction(from: try email(at: receiptFile)), name)
            let expected = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: expectedFile(for: receiptFile)))
            assertReading(transaction, matches: expected, fixture: name)
        }
    }

    func testEveryTemplateDecodesAndEveryVariantHasAFixture() throws {
        let files = TemplateLibrary.templateFiles(in: Self.templatesFolder)
        XCTAssertEqual(templates().count, files.count, "a template failed to decode")
        let covered = try Set(receiptFiles().map { file in
            try JSONDecoder().decode(Expected.self, from: Data(contentsOf: expectedFile(for: file))).source
        })
        for template in templates() {
            for variant in template.variants {
                XCTAssertTrue(covered.contains("\(template.id)/\(variant.id)"), "\(template.id)/\(variant.id) has no fixture")
            }
        }
    }

    func testOnlyTheTemplatesOwnVerifiedSenderIsAccepted() throws {
        let extractor = try XCTUnwrap(templates().first { $0.id == "id.blu" }).extractorForTest
        let receipt = try fixtureReceipt("id/blu/fixtures/qris")
        XCTAssertTrue(extractor.accepts(VerifiedEmail(receipt: receipt)))
        let otherSender = SealedReceipt(from: "promo@blubybcadigital.id", domain: receipt.domain, subject: receipt.subject, date: receipt.date)
        XCTAssertFalse(extractor.accepts(VerifiedEmail(receipt: otherSender)))
        let otherDomain = SealedReceipt(from: receipt.from, domain: "evil.test", subject: receipt.subject, date: receipt.date)
        XCTAssertFalse(extractor.accepts(VerifiedEmail(receipt: otherDomain)))
    }

    func testAReceiptMissingARequiredFieldIsNotRead() throws {
        var receipt = try fixtureReceipt("id/blu/fixtures/qris")
        receipt.nodes = receipt.nodes?.filter { $0.text != "No. Ref blu" }
        let reader = TransactionReader(extractors: templates().map(TemplateExtractor.init(template:)))
        XCTAssertNil(reader.transaction(from: VerifiedEmail(receipt: receipt)))
    }

    func testAValueOutsideOneOfMeansTheVariantDoesNotFit() throws {
        var receipt = try fixtureReceipt("id/bca/fixtures/qris")
        receipt.nodes = receipt.nodes?.map { $0.text == "Successful" ? ReceiptTextNode(text: "Failed", row: $0.row, column: $0.column, columns: $0.columns) : $0 }
        let reader = TransactionReader(extractors: templates().map(TemplateExtractor.init(template:)))
        XCTAssertNil(reader.transaction(from: VerifiedEmail(receipt: receipt)))
    }

    func testAHeaderDateFieldNeedsTheDateHeader() throws {
        let receipt = try fixtureReceipt("id/jago/fixtures/debit-card")
        let undated = SealedReceipt(from: receipt.from, domain: receipt.domain, subject: receipt.subject, date: "", nodes: receipt.nodes)
        let reader = TransactionReader(extractors: templates().map(TemplateExtractor.init(template:)))
        XCTAssertNotNil(reader.transaction(from: VerifiedEmail(receipt: receipt)))
        XCTAssertNil(reader.transaction(from: VerifiedEmail(receipt: undated)))
    }

    func testOtherMailFromABankSenderIsNotRead() throws {
        let receipt = try fixtureReceipt("id/bri/fixtures/transfer-bri")
        let notice = SealedReceipt(from: receipt.from, domain: receipt.domain, subject: "Kode OTP BRImo", date: receipt.date, nodes: receipt.nodes)
        let reader = TransactionReader(extractors: templates().map(TemplateExtractor.init(template:)))
        XCTAssertNil(reader.transaction(from: VerifiedEmail(receipt: notice)))
    }

    func testIncompleteReceiptsAreMarkedForReview() throws {
        var receipt = try fixtureReceipt("id/blu/fixtures/refund")
        receipt.truncated = true
        let reader = TransactionReader(extractors: templates().map(TemplateExtractor.init(template:)))
        XCTAssertEqual(reader.transaction(from: VerifiedEmail(receipt: receipt))?.needsReview, true)
    }

    // MARK: Fixtures

    private func templates() -> [TransactionTemplate] {
        TemplateLibrary.templates(in: Self.templatesFolder)
    }

    private func receiptFiles() throws -> [URL] {
        let files = FileManager.default.enumerator(at: Self.templatesFolder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        return files.filter { $0.lastPathComponent.hasSuffix(".receipt.json") }.sorted { $0.path < $1.path }
    }

    private func expectedFile(for receiptFile: URL) -> URL {
        URL(fileURLWithPath: receiptFile.path.replacingOccurrences(of: ".receipt.json", with: ".expected.json"))
    }

    private func email(at receiptFile: URL) throws -> VerifiedEmail {
        VerifiedEmail(receipt: try JSONDecoder().decode(SealedReceipt.self, from: Data(contentsOf: receiptFile)))
    }

    private func fixtureReceipt(_ path: String) throws -> SealedReceipt {
        let file = Self.templatesFolder.appending(path: "\(path).receipt.json")
        return try JSONDecoder().decode(SealedReceipt.self, from: Data(contentsOf: file))
    }

    private func assertReading(_ transaction: Transaction, matches expected: Expected, fixture: String) {
        XCTAssertEqual(transaction.source, expected.source, fixture)
        XCTAssertEqual(transaction.kind.rawValue, expected.kind, fixture)
        XCTAssertEqual(transaction.amount, Money(amount: Decimal(string: expected.amount)!, currency: expected.currency), fixture)
        XCTAssertEqual(transaction.occurredAt, ISO8601DateFormatter().date(from: expected.occurredAt), fixture)
        XCTAssertEqual(transaction.channel, expected.channel, fixture)
        XCTAssertEqual(transaction.reference, expected.reference, fixture)
        XCTAssertEqual(transaction.counterparty, expected.counterparty, fixture)
        XCTAssertEqual(transaction.instrument, expected.instrument, fixture)
        XCTAssertEqual(transaction.extras.mapValues(\.writtenForTest), expected.extras, fixture)
        XCTAssertFalse(transaction.needsReview, fixture)
    }
}

private extension TransactionTemplate {
    var extractorForTest: TemplateExtractor { TemplateExtractor(template: self) }
}

private extension TransactionValue {
    /// How expected.json writes values: text as is, money as "<amount> <currency>".
    var writtenForTest: String {
        switch self {
        case .text(let text): text
        case .money(let money): "\(money.amount) \(money.currency)"
        case .date(let date): ISO8601DateFormatter().string(from: date)
        }
    }
}

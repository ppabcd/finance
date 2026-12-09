import CryptoKit
import XCTest
@testable import Finance

final class TransactionReadingTests: XCTestCase {
    private let indonesian = TemplateLocale(preset: "id-ID").resolved
    private let english = TemplateLocale(preset: "en-ID").resolved

    func testMoneyInEitherWritingAndSign() {
        let rupiah = MoneyReading(locale: indonesian)
        XCTAssertEqual(rupiah.money(in: "Rp1.250.000,00"), Money(amount: 1_250_000, currency: "IDR"))
        XCTAssertEqual(rupiah.money(in: "- Rp 2.500,50"), Money(amount: Decimal(string: "-2500.5")!, currency: "IDR"))
        XCTAssertEqual(rupiah.money(in: "Rp99.999"), Money(amount: 99_999, currency: "IDR"))
        XCTAssertEqual(rupiah.money(in: "USD 10,00"), Money(amount: 10, currency: "USD"))
        XCTAssertEqual(MoneyReading(locale: english).money(in: "IDR 1,234,567.89"),
                       Money(amount: Decimal(string: "1234567.89")!, currency: "IDR"))
        XCTAssertNil(rupiah.money(in: "-"))
    }

    func testDatesInIndonesianAndEnglishMonthsWithoutTheZoneName() throws {
        let jakarta = try XCTUnwrap(TimeZone(identifier: "Asia/Jakarta"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = jakarta
        let expected = calendar.date(from: DateComponents(year: 2026, month: 10, day: 9, hour: 8, minute: 36, second: 1))
        XCTAssertEqual(DateReading(locale: indonesian).date(in: "09 Okt 2026 08:36:01 WIB"), expected)
        XCTAssertEqual(DateReading(locale: english).date(in: "09 Oct 2026 08:36:01"), expected)
        XCTAssertNil(DateReading(locale: indonesian).date(in: "kemarin"))
    }

    func testDatesWithSeparatorsAndEnglishMonthsInAnIndonesianTemplate() throws {
        var locale = TemplateLocale(preset: "id-ID")
        locale.dateFormats = ["dd MMMM yyyy, HH:mm:ss", "dd MMM yyyy, HH:mm:ss"]
        let reading = DateReading(locale: locale.resolved)
        let expected = try jakartaDate(DateComponents(year: 2026, month: 12, day: 1, hour: 15, minute: 20, second: 8))
        XCTAssertEqual(reading.date(in: "01 Desember 2026 , 15:20:08 WIB"), expected)
        XCTAssertEqual(reading.date(in: "01 Dec 2026 | 15:20:08 WIB"), expected)
        XCTAssertEqual(reading.date(in: "01 Des 2026, 15:20:08 WIB"), expected)
    }

    func testEmailDateHeaders() throws {
        let expected = try jakartaDate(DateComponents(year: 2026, month: 12, day: 2, hour: 18, minute: 21, second: 5))
        XCTAssertEqual(DateReading.emailDate(in: "Wed, 2 Dec 2026 18:21:05 +0700 (WIB)"), expected)
        XCTAssertEqual(DateReading.emailDate(in: "Wed, 02 Dec 2026 11:21:05 +0000"), expected)
        XCTAssertNil(DateReading.emailDate(in: ""))
    }

    func testAccountsKeepTheirLastFourDigits() {
        XCTAssertEqual(AccountReading.lastFour(of: "•••• •••• •••• 0001"), "0001")
        XCTAssertEqual(AccountReading.lastFour(of: "0000 1111 22"), "1122")
        XCTAssertNil(AccountReading.lastFour(of: "*12"))
    }

    func testMaskedAccountsKeepOnlyTheDigitsAfterTheMask() {
        XCTAssertEqual(AccountReading.lastFour(of: "0000xxxx01"), "01")
        XCTAssertEqual(AccountReading.lastFour(of: "BUDI - 0000****01"), "01")
        XCTAssertEqual(AccountReading.lastFour(of: "0000****01 - BUDI - IDR/TAHAPAN"), "01")
        XCTAssertEqual(AccountReading.lastFour(of: "0000 **** **** 001"), "001")
        XCTAssertEqual(AccountReading.lastFour(of: "Pocket • 000011112222"), "2222")
    }

    func testSameRowValuesKeepTheirLines() {
        let nodes = [
            threeColumnCell("To", row: 2, column: 0), threeColumnCell("SITI", row: 2, column: 2),
            threeColumnCell("BANK • 0001", row: 2, column: 2),
        ]
        let text = receiptText(nodes, layout: ReceiptLayout(values: .sameRow), labels: ["To"])
        XCTAssertEqual(text.valueLines(forLabel: "To"), ["SITI", "BANK • 0001"])
        XCTAssertEqual(text.value(forLabel: "To"), "SITI BANK • 0001")
    }

    func testFollowingValuesStopAtKnownLabelsAndAtANewTableRow() {
        let nodes = [
            node("Total", row: 1), node("Rp", row: 1), node("5.000", row: 1),
            node("TOKO", row: 2, columns: 3), node("Lokasi", row: 1), node("Domestik", row: 1),
        ]
        let text = receiptText(nodes, layout: ReceiptLayout(values: .following), labels: ["Total", "Lokasi"])
        XCTAssertEqual(text.value(forLabel: "Total"), "Rp 5.000")
        XCTAssertEqual(text.value(forLabel: "Lokasi"), "Domestik")
        XCTAssertNil(text.value(forLabel: "Tota"))
    }

    func testSameRowValuesTakeTheLastCellAndSkipTheColon() {
        let nodes = [
            threeColumnCell("Amount", row: 4, column: 0), threeColumnCell(":", row: 4, column: 1),
            threeColumnCell("IDR 50,000.00", row: 4, column: 2),
        ]
        let text = receiptText(nodes, layout: ReceiptLayout(values: .sameRow), labels: ["Amount"])
        XCTAssertEqual(text.value(forLabel: "Amount"), "IDR 50,000.00")
    }

    /// Sealed by worker/src/seal.js for the same throwaway key RelayEnvelopeTests uses.
    func testOpensAReceiptTheWorkerSealed() throws {
        let delivery = try JSONDecoder().decode(RelayDelivery.self, from: Data(Self.workerSealedReceipt.utf8))
        XCTAssertEqual(delivery.kind, .transaction)
        let key = try RelayEnvelopeTests.recipientKey()
        let receipt = try TransactionCipher.open(delivery.envelope, with: key)
        XCTAssertEqual(receipt.domain, "bank.example")
        XCTAssertEqual(receipt.nodes?.map(\.text), ["Nominal", "Rp1.000,00"])
        XCTAssertEqual(receipt.nodes?.last?.column, 1)
        XCTAssertThrowsError(try RelayEnvelope.open(delivery.envelope, as: .confirmation, with: key))
        XCTAssertThrowsError(try TransactionCipher.open(delivery.envelope, with: Curve25519.KeyAgreement.PrivateKey()))
    }

    static let workerSealedReceipt = """
    {"id":"d3","kind":"transaction","receivedAt":1765000000000,"expiresAt":1765604800000,"envelope":{"v":1,
    "epk":"J05Q3Yv4r4kUlVEmpB1+8e695eceCSvqzCKoX50ihDw=","nonce":"2pWrAaCcW4cqJ6YE",
    "ct":"amB2pajs0D8BDi+Ufo4QnZMjgPtHnX0LVe4SP/96gqJk0+YCdn+M+8J/j4sg9QmxxcP4e2KX/tdW7HINxaKsd9UODmAt7dHGZLiknED41BpkZ9anNn4JhTu4S8MAJjYtAxIvC59XJ5TpQCm/ns36RO2V+93f3niuEOMn7WKcgXQpirtxmTD4OoZysmevhqjm5RCV5lO4X1Yi8CYqqxMj3bkwWfJPEa/y4G9N03Q="}}
    """

    private func jakartaDate(_ components: DateComponents) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Jakarta"))
        return try XCTUnwrap(calendar.date(from: components))
    }

    private func node(_ text: String, row: Int, columns: Int = 1) -> ReceiptTextNode {
        ReceiptTextNode(text: text, row: row, column: 0, columns: columns)
    }

    private func threeColumnCell(_ text: String, row: Int, column: Int) -> ReceiptTextNode {
        ReceiptTextNode(text: text, row: row, column: column, columns: 3)
    }

    private func receiptText(_ nodes: [ReceiptTextNode], layout: ReceiptLayout, labels: Set<String>) -> ReceiptText {
        let receipt = SealedReceipt(from: "a@bank.example", domain: "bank.example", subject: "", date: "", nodes: nodes)
        return ReceiptText(email: VerifiedEmail(receipt: receipt), layout: layout, fieldLabels: labels)
    }
}

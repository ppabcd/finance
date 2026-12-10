import XCTest
@testable import Finance

final class TransactionDetailTests: XCTestCase {
    func testFieldNamesReadAsWords() {
        XCTAssertEqual(TransactionDetailView.fieldName("adminFee"), "Admin fee")
        XCTAssertEqual(TransactionDetailView.fieldName("total_amount"), "Total amount")
    }

    func testTheReceiptTextIsItsVisiblePiecesOrTheRawEmail() {
        var receipt = SealedReceipt(from: "a@b.id", domain: "b.id", subject: "s", date: "d")
        receipt.nodes = [ReceiptTextNode(text: "Total"), ReceiptTextNode(text: "Rp10.000")]
        XCTAssertEqual(TransactionDetailView.receiptText(receipt), "Total\nRp10.000")
        receipt.nodes = nil
        receipt.raw = "raw email"
        XCTAssertEqual(TransactionDetailView.receiptText(receipt), "raw email")
    }

    func testKindsAndValuesHavePlainNames() {
        XCTAssertEqual(TransactionDetailView.kindName(.transferOut, ownTransfer: false), "Transfer out")
        XCTAssertEqual(TransactionDetailView.kindName(.expense, ownTransfer: true), "Between my accounts")
        XCTAssertEqual(TransactionDetailView.text(of: .text("QRIS")), "QRIS")
    }
}

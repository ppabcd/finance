import XCTest
@testable import Finance

final class MonthSummaryTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }

    func testSpendingLeavesOutOwnTransfersAndSubtractsRefunds() {
        let december = MonthSummary.month(containing: date(2026, 12, 15), calendar: calendar)
        let entries = [
            entry(.expense, rupiah(100_000), on: date(2026, 12, 1)),
            entry(.transferOut, rupiah(50_000), on: date(2026, 12, 2)),
            ownTransfer(entry(.transferOut, rupiah(750_000), on: date(2026, 12, 3))),
            entry(.refund, rupiah(20_000), on: date(2026, 12, 4)),
            entry(.income, rupiah(1_000_000), on: date(2026, 12, 5)),
            entry(.expense, Money(amount: 5, currency: "USD"), on: date(2026, 12, 6)),
            entry(.expense, rupiah(999_999), on: date(2026, 11, 30)),
            unread(on: date(2026, 12, 7)),
        ]
        let summary = MonthSummary(of: entries, in: december)
        XCTAssertEqual(summary.spent, ["IDR": 130_000, "USD": 5])
        XCTAssertEqual(summary.received, ["IDR": 1_000_000])
        XCTAssertEqual(summary.unreadCount, 1)
        let rupiah = MoneyText.formatted(Money(amount: 130_000, currency: "IDR"))
        XCTAssertTrue(MonthTotalsLine.formatted(["USD": 5, "IDR": 130_000]).hasPrefix(rupiah), "rupiah comes first, in any region")
    }

    func testMidnightOnTheFirstBelongsToTheNewMonthOnly() {
        let november = MonthSummary.month(containing: date(2026, 11, 10), calendar: calendar)
        let december = MonthSummary.month(1, after: november, calendar: calendar)
        XCTAssertFalse(november.holds(date(2026, 12, 1)))
        XCTAssertTrue(december.holds(date(2026, 12, 1)))
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func rupiah(_ amount: Decimal) -> Money {
        Money(amount: amount, currency: "IDR")
    }

    private func entry(_ kind: Transaction.Kind, _ money: Money, on day: Date) -> LedgerEntry {
        let transaction = Transaction(kind: kind, amount: money, occurredAt: day, source: "test")
        return LedgerEntry(id: UUID().uuidString, receipt: receipt(at: day), transaction: transaction)
    }

    private func ownTransfer(_ entry: LedgerEntry) -> LedgerEntry {
        var marked = entry
        marked.marking = .marked
        return marked
    }

    private func unread(on day: Date) -> LedgerEntry {
        LedgerEntry(id: UUID().uuidString, receipt: receipt(at: day), transaction: nil)
    }

    private func receipt(at day: Date) -> SealedReceipt {
        SealedReceipt(from: "bank@example.invalid", domain: "example.invalid", subject: "", date: "", receivedAt: day.timeIntervalSince1970 * 1000)
    }
}

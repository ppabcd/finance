import Foundation

/// One calendar month of the ledger: what went out, what came in, and what couldn't be read.
/// Transfers between the owner's own accounts count as neither; refunds lower the spending.
struct MonthSummary: Equatable {
    let month: DateInterval
    /// By currency, so a purchase in USD isn't added to rupiah.
    var spent: [String: Decimal] = [:]
    var received: [String: Decimal] = [:]
    var unreadCount = 0

    init(of entries: [LedgerEntry], in month: DateInterval) {
        self.month = month
        for entry in entries where month.holds(entry.occurredDate) {
            add(entry)
        }
    }

    static func month(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 0)
    }

    static func month(_ count: Int, after month: DateInterval, calendar: Calendar = .current) -> DateInterval {
        let shifted = calendar.date(byAdding: .month, value: count, to: month.start) ?? month.start
        return Self.month(containing: shifted, calendar: calendar)
    }

    private mutating func add(_ entry: LedgerEntry) {
        guard let transaction = entry.transaction else { return unreadCount += 1 }
        guard !entry.isOwnTransfer else { return }
        let money = transaction.amount
        switch transaction.kind {
        case .expense, .transferOut: spent[money.currency, default: 0] += money.amount
        case .refund: spent[money.currency, default: 0] -= money.amount
        case .income: received[money.currency, default: 0] += money.amount
        }
    }
}

extension LedgerEntry {
    /// When it happened, or when the receipt arrived if it couldn't be read.
    var occurredDate: Date {
        transaction?.occurredAt ?? Date(timeIntervalSince1970: (receipt.receivedAt ?? 0) / 1000)
    }
}

extension DateInterval {
    /// Start included, end not: midnight on the 1st belongs to the new month only.
    func holds(_ date: Date) -> Bool {
        date >= start && date < end
    }
}

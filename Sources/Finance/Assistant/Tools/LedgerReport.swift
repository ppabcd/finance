import Foundation

/// The ledger as the assistant sees it: amounts, dates, kinds, counterparties and categories.
/// Never the owner's own account or card digits, bank references, or the receipts' text.
struct LedgerReport {
    private static let topCount = 8

    let entries: [LedgerEntry]
    let month: DateInterval

    var summary: JSONValue {
        let totals = MonthSummary(of: entries, in: month)
        return [
            "month": .string(MonthKey.key(for: month)),
            "spent": Self.amounts(totals.spent),
            "received": Self.amounts(totals.received),
            "transactions": .number(Double(entries.count)),
            "unread_receipts": .number(Double(totals.unreadCount)),
            "own_transfers": .number(Double(entries.filter(\.isOwnTransfer).count)),
            "spent_by_category": grouped(by: { $0.category ?? "Uncategorized" }),
            "spent_by_bank": grouped(by: { BankNames.name(of: $0) }),
            "top_counterparties": grouped(by: { $0.transaction?.counterparty.map(SensitiveText.masked) ?? "Unknown" }),
        ]
    }

    var rows: [JSONValue] {
        entries.compactMap { entry in
            guard let transaction = entry.transaction else { return nil }
            return [
                "id": .string(entry.id),
                "date": .string(transaction.occurredAt.formatted(.iso8601)),
                "kind": .string(transaction.kind.rawValue),
                "amount": .number(NSDecimalNumber(decimal: transaction.amount.amount).doubleValue),
                "currency": .string(transaction.amount.currency),
                "bank": .string(BankNames.name(of: entry)),
                "counterparty": transaction.counterparty.map { .string(SensitiveText.masked($0)) } ?? .null,
                "channel": transaction.channel.map(JSONValue.string) ?? .null,
                "category": entry.category.map(JSONValue.string) ?? .null,
                "own_transfer": .bool(entry.isOwnTransfer),
            ]
        }
    }

    /// Spending (expenses and transfers out, less refunds) per group, biggest first.
    private func grouped(by group: (LedgerEntry) -> String) -> JSONValue {
        var totals: [String: Decimal] = [:]
        for entry in entries where !entry.isOwnTransfer {
            guard let transaction = entry.transaction, let sign = Self.spendingSign(of: transaction.kind) else { continue }
            totals["\(group(entry)) (\(transaction.amount.currency))", default: 0] += sign * transaction.amount.amount
        }
        let top = totals.sorted { $0.value > $1.value }.prefix(Self.topCount)
        return .object(Dictionary(uniqueKeysWithValues: top.map { ($0.key, Self.number($0.value)) }))
    }

    private static func spendingSign(of kind: Transaction.Kind) -> Decimal? {
        switch kind {
        case .expense, .transferOut: 1
        case .refund: -1
        case .income: nil
        }
    }

    private static func amounts(_ byCurrency: [String: Decimal]) -> JSONValue {
        .object(byCurrency.mapValues(number))
    }

    private static func number(_ amount: Decimal) -> JSONValue {
        .number(NSDecimalNumber(decimal: amount).doubleValue)
    }
}

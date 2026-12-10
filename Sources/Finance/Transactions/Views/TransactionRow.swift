import SwiftUI

/// One recorded receipt: what was read from it, or that no template could read it yet.
struct TransactionRow: View {
    let entry: LedgerEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let transaction = entry.transaction {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(entry.isOwnTransfer ? MoneyText.formatted(transaction.amount) : MoneyText.signed(transaction))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(tint)
                    if transaction.needsReview {
                        Text("Check").font(.caption2).foregroundStyle(.orange)
                            .help(transaction.isAssistantReading ? "Read by the assistant" : "Read from an incomplete email")
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var title: String {
        guard let transaction = entry.transaction else { return entry.receipt.subject }
        return transaction.counterparty ?? transaction.channel ?? entry.receipt.subject
    }

    private var subtitle: String {
        guard let transaction = entry.transaction else { return "Not read yet · \(entry.receipt.from)" }
        let date = transaction.occurredAt.formatted(date: .abbreviated, time: .shortened)
        let ownTransfer = entry.isOwnTransfer ? entry.ownTransferBank.map { "To my \($0)" } ?? "Between my accounts" : nil
        return [date, BankNames.name(of: entry), entry.category, transaction.channel, ownTransfer]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var symbol: String {
        if entry.isOwnTransfer { return "arrow.left.arrow.right" }
        switch entry.transaction?.kind {
        case .income: return "arrow.down.left"
        case .refund: return "arrow.uturn.backward"
        case .transferOut: return "arrow.up.right"
        case .expense: return "cart"
        case nil: return "questionmark.circle"
        }
    }

    private var tint: Color {
        if entry.isOwnTransfer { return .secondary }
        switch entry.transaction?.kind {
        case .income, .refund: return .green
        case .expense, .transferOut: return .primary
        case nil: return .secondary
        }
    }
}

enum MoneyText {
    static func formatted(_ money: Money) -> String {
        formatted(money, locale: .current)
    }

    /// In the owner's own number format; cents only when there are any.
    static func formatted(_ money: Money, locale: Locale) -> String {
        let isWhole = NSDecimalNumber(decimal: money.amount).doubleValue.truncatingRemainder(dividingBy: 1) == 0
        return money.amount.formatted(.currency(code: money.currency).locale(locale).precision(.fractionLength(isWhole ? 0 : 2)))
    }

    /// Money in shows a plus, money out a minus.
    static func signed(_ transaction: Transaction) -> String {
        let isIncoming = transaction.kind == .income || transaction.kind == .refund
        return (isIncoming ? "+" : "−") + formatted(transaction.amount)
    }
}

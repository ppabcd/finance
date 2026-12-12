import SwiftUI

/// Everything about one recorded receipt: what was read from it and the receipt itself. Opened by
/// clicking a row; shown only on this Mac, like the list.
struct TransactionDetailView: View {
    let entry: LedgerEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            summary
            Form {
                if let transaction = entry.transaction { readFields(transaction) }
                receiptFields
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        #if os(macOS)
        // A sheet's size on the Mac; on iPhone the sheet takes the screen's width.
        .frame(minWidth: 460, idealWidth: 520, minHeight: 480, idealHeight: 620)
        #endif
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.transaction?.counterparty ?? entry.receipt.subject).font(.title3.bold()).lineLimit(2)
                Text(entry.occurredDate.formatted(date: .complete, time: .shortened)).foregroundStyle(.secondary)
            }
            Spacer()
            if let transaction = entry.transaction {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(entry.isOwnTransfer ? MoneyText.formatted(transaction.amount) : MoneyText.signed(transaction))
                        .font(.title2.monospacedDigit().bold())
                        .foregroundStyle(transaction.kind == .income || transaction.kind == .refund ? .green : .primary)
                    Text(Self.kindName(transaction.kind, ownTransfer: entry.isOwnTransfer)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func readFields(_ transaction: Transaction) -> some View {
        Section("Transaction") {
            row("Bank", BankNames.name(of: entry))
            row("Counterparty", transaction.counterparty)
            row("Channel", transaction.channel)
            row("Category", entry.category ?? "None")
            row("My account or card", transaction.instrument.map { "•••• \($0)" })
            row("Own transfer", entry.isOwnTransfer ? entry.ownTransferBank.map { "To my \($0)" } ?? "Between my accounts" : nil)
            row("Reference", transaction.reference)
            ForEach(transaction.extras.sorted { $0.key < $1.key }, id: \.key) { name, value in
                row(Self.fieldName(name), Self.text(of: value))
            }
            row("Read by", transaction.isAssistantReading ? "The assistant" : "Template \(transaction.source)")
            if transaction.needsReview {
                Label("Check this one: the reading is a guess, or the email arrived incomplete.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    private var receiptFields: some View {
        Section("Receipt email") {
            row("Subject", entry.receipt.subject)
            row("From", entry.receipt.from)
            row("Received", entry.receipt.receivedAt.map { Date(timeIntervalSince1970: $0 / 1000).formatted(date: .abbreviated, time: .shortened) })
            if entry.transaction == nil { Text("No template could read this receipt yet.").foregroundStyle(.secondary) }
            DisclosureGroup("Receipt text") {
                ScrollView {
                    Text(Self.receiptText(entry.receipt)).font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        }
    }

    @ViewBuilder private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(label) { Text(value).textSelection(.enabled).multilineTextAlignment(.trailing) }
        }
    }

    /// The receipt's visible text, one piece per line; the raw email when it couldn't be reduced.
    static func receiptText(_ receipt: SealedReceipt) -> String {
        if let nodes = receipt.nodes { return nodes.map(\.text).joined(separator: "\n") }
        return String((receipt.raw ?? "").prefix(20_000))
    }

    static func kindName(_ kind: Transaction.Kind, ownTransfer: Bool) -> String {
        if ownTransfer { return "Between my accounts" }
        switch kind {
        case .expense: return "Spending"
        case .income: return "Money in"
        case .transferOut: return "Transfer out"
        case .refund: return "Refund"
        }
    }

    /// "adminFee" as "Admin fee", "total_amount" as "Total amount".
    static func fieldName(_ name: String) -> String {
        let spaced = name.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).lowercased()
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    static func text(of value: TransactionValue) -> String {
        switch value {
        case .text(let text): text
        case .money(let money): MoneyText.formatted(money)
        case .date(let date): date.formatted(date: .abbreviated, time: .shortened)
        }
    }
}

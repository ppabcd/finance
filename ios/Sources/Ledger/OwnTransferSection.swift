import SwiftUI

/// Money moved between the owner's own accounts counts as neither spending nor income: mark or
/// unmark one entry, or remember its counterparty as one of the owner's accounts for good.
struct OwnTransferSection: View {
    let entry: LedgerEntry
    let onFailure: (String?) -> Void

    @EnvironmentObject private var ledger: TransactionLedger

    private static let knownBanks = TransactionSources
        .available(from: TemplateLibrary.bundledFolder.map(TemplateLibrary.templates(in:)) ?? [])
        .map(\.name)

    var body: some View {
        if entry.transaction != nil {
            Section {
                marking
                rememberedAccount
            } header: {
                Text("Own transfer")
            } footer: {
                Text("Transfers between your own accounts count as neither spending nor income.")
            }
        }
    }

    @ViewBuilder
    private var marking: some View {
        if entry.isOwnTransfer {
            LabeledContent("Marked", value: entry.ownTransferBank.map { "To my \($0)" } ?? "Between my accounts")
            Button("Not a Transfer to My Account") { attempt { try ledger.unmarkOwnTransfer(entry) } }
        }
        Menu(entry.isOwnTransfer ? "Change My Bank" : "Mark as Transfer to My Account") { bankChoices }
    }

    @ViewBuilder
    private var rememberedAccount: some View {
        if let remembered = ledger.ownAccount(matching: entry) {
            Button("Forget \(remembered.label) as My Account") { attempt { try ledger.forgetOwnAccount(remembered) } }
        } else if let account = OwnAccount(of: entry), entry.transaction?.kind != .expense {
            Button("Always Treat \(account.label) as My Account") { attempt { try ledger.rememberOwnAccount(of: entry) } }
        }
    }

    /// The bank the receipt names first, then the banks the app has templates for.
    @ViewBuilder
    private var bankChoices: some View {
        let named = entry.transaction?.counterpartyBank
        ForEach([named].compactMap { $0 } + Self.knownBanks.filter { $0 != named }, id: \.self) { bank in
            Button(bank) { attempt { try ledger.markOwnTransfer(entry, toBank: bank) } }
        }
        Button("Other Bank") { attempt { try ledger.markOwnTransfer(entry, toBank: nil) } }
    }

    private func attempt(_ change: () throws -> Void) {
        do {
            try change()
            onFailure(nil)
        } catch {
            onFailure(error.localizedDescription)
        }
    }
}

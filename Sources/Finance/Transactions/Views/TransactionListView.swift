import SwiftUI

/// The main window's ledger: one month of receipts recorded from the owner's banks, newest first.
/// The list is loaded only while it is on screen.
struct TransactionListView: View {
    @EnvironmentObject private var ledger: TransactionLedger
    @EnvironmentObject private var navigation: AppNavigation
    @State private var failure: String?
    @State private var shownEntry: LedgerEntry?
    @EnvironmentObject private var assistant: Assistant

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            RelayNotices()
            if let message = failure ?? ledger.loadError { ErrorBanner(message: message) }
            content
        }
        .onAppear(perform: ledger.beginShowing)
        .onDisappear(perform: ledger.endShowing)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            MonthHeader(month: $navigation.month, summary: MonthSummary(of: ledger.entries, in: navigation.month))
            Spacer()
            Button { attempt(ledger.rereadAll) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Read every stored receipt again with the current templates")
            if assistant.isEnabled {
                Button { navigation.isShowingAssistant.toggle() } label: { Image(systemName: "sparkles") }
                    .buttonStyle(.borderless)
                    .help(navigation.isShowingAssistant ? "Hide the assistant" : "Show the assistant")
            }
            Button(action: navigation.openSettings) { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Relay, Gmail, banks and lock settings")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if ledger.entries.isEmpty {
            StatusMessageView(
                symbol: "tray",
                message: "No transactions yet. In Settings, choose your banks, then import the Gmail filter.",
                action: .init(title: "Open Settings…", onTap: navigation.openSettings)
            )
        } else if monthEntries.isEmpty {
            StatusMessageView(symbol: "calendar", message: "Nothing recorded this month.", action: nil)
        } else {
            List(monthEntries) { entry in
                TransactionRow(entry: entry)
                    .contentShape(Rectangle())
                    .onTapGesture { shownEntry = entry }
                    .contextMenu {
                        Button("Show Details") { shownEntry = entry }
                        Divider()
                        TransactionMenu(entry: entry, onFailure: { failure = $0 })
                    }
            }
            .listStyle(.inset)
            .sheet(item: $shownEntry) { TransactionDetailView(entry: $0) }
        }
    }

    private var monthEntries: [LedgerEntry] {
        ledger.entries.filter { navigation.month.holds($0.occurredDate) }
    }

    private func attempt(_ change: () throws -> Void) {
        do {
            try change()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// A row's context menu: own-transfer marking, remembered accounts, delete.
struct TransactionMenu: View {
    let entry: LedgerEntry
    let onFailure: (String?) -> Void

    @EnvironmentObject private var ledger: TransactionLedger
    @EnvironmentObject private var assistant: Assistant

    var body: some View {
        if entry.transaction != nil {
            Menu("Category") { categoryChoices }
        } else if assistant.isEnabled {
            Button("Read with Assistant") { assistant.readReceipt(entry) }.disabled(assistant.isWorking)
        }
        if entry.isOwnTransfer {
            Button("Not a Transfer to My Account") { attempt { try ledger.unmarkOwnTransfer(entry) } }
        }
        if entry.transaction != nil {
            Menu(entry.isOwnTransfer ? "Change My Bank" : "Mark as Transfer to My Account") { bankChoices }
        }
        if let remembered = ledger.ownAccount(matching: entry) {
            Button("Forget \(remembered.label) as My Account") { attempt { try ledger.forgetOwnAccount(remembered) } }
        } else if let account = OwnAccount(of: entry), entry.transaction?.kind != .expense {
            Button("Always Treat \(account.label) as My Account") { attempt { try ledger.rememberOwnAccount(of: entry) } }
        }
        Divider()
        Button("Delete", role: .destructive) { attempt { try ledger.delete(entry) } }
    }

    @ViewBuilder
    private var categoryChoices: some View {
        ForEach(ledger.categories, id: \.self) { name in
            Toggle(name, isOn: Binding(get: { entry.category == name }, set: { chosen in
                attempt { try ledger.setCategory(chosen ? name : nil, forEntryID: entry.id) }
            }))
        }
        Divider()
        Button("None") { attempt { try ledger.setCategory(nil, forEntryID: entry.id) } }
    }

    /// The bank the receipt names first, then the banks the app has templates for.
    @ViewBuilder
    private var bankChoices: some View {
        let named = entry.transaction?.counterpartyBank
        ForEach(([named].compactMap { $0 } + Self.knownBanks.filter { $0 != named }), id: \.self) { bank in
            Button(bank) { attempt { try ledger.markOwnTransfer(entry, toBank: bank) } }
        }
        Button("Other Bank") { attempt { try ledger.markOwnTransfer(entry, toBank: nil) } }
    }

    private static let knownBanks = TransactionSources
        .available(from: TemplateLibrary.bundledFolder.map(TemplateLibrary.templates(in:)) ?? [])
        .map(\.name)

    private func attempt(_ change: () throws -> Void) {
        do {
            try change()
            onFailure(nil)
        } catch {
            onFailure(error.localizedDescription)
        }
    }
}

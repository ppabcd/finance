import SwiftUI

/// One month of the ledger: its totals, then its receipts grouped by day, newest first. The list is
/// loaded only while this screen is shown, like the Mac's window.
struct LedgerScreen: View {
    @EnvironmentObject private var ledger: TransactionLedger
    @EnvironmentObject private var relay: IOSRelayClient
    @State private var month = MonthSummary.month(containing: .now)
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    MonthHeader(month: $month, summary: MonthSummary(of: ledger.entries, in: month))
                    if let message = failure ?? ledger.loadError { ErrorBanner(message: message) }
                }
                days
            }
            .listStyle(.insetGrouped)
            .overlay { emptyState }
            .navigationTitle("Ledger")
            .navigationDestination(for: String.self) { EntryScreen(entryID: $0) }
            .refreshable { await relay.becomeActive() }
        }
        .onAppear(perform: ledger.beginShowing)
        .onDisappear(perform: ledger.endShowing)
    }

    private var days: some View {
        ForEach(LedgerDay.days(of: ledger.entries, in: month)) { day in
            Section(day.title) {
                ForEach(day.entries) { entry in
                    NavigationLink(value: entry.id) { TransactionRow(entry: entry) }
                        .swipeActions { deleteButton(for: entry) }
                }
            }
        }
    }

    private func deleteButton(for entry: LedgerEntry) -> some View {
        Button(role: .destructive) {
            attempt { try ledger.delete(entry) }
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if ledger.entries.isEmpty {
            ContentUnavailableView(
                "No transactions yet",
                systemImage: "tray",
                description: Text(relay.isPaired ? "Receipts appear here as your banks send them."
                                  : "Pair this iPhone with your Mac in Settings.")
            )
        } else if !ledger.entries.contains(where: { month.holds($0.occurredDate) }) {
            ContentUnavailableView("Nothing recorded this month", systemImage: "calendar")
        }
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

/// The receipts of one calendar day, for the ledger's sections.
struct LedgerDay: Identifiable {
    let day: Date
    let entries: [LedgerEntry]

    var id: Date { day }

    var title: String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// Newest day first, and newest receipt first within a day.
    static func days(of entries: [LedgerEntry], in month: DateInterval, calendar: Calendar = .current) -> [LedgerDay] {
        let inMonth = entries.filter { month.holds($0.occurredDate) }
        let byDay = Dictionary(grouping: inMonth) { calendar.startOfDay(for: $0.occurredDate) }
        return byDay
            .map { LedgerDay(day: $0.key, entries: $0.value.sorted { $0.occurredDate > $1.occurredDate }) }
            .sorted { $0.day > $1.day }
    }
}

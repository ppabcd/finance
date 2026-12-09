import SwiftUI

/// The menu bar popover: this month's totals and the latest transactions, with a way into the
/// main window. Renders nothing while closed, and nothing from the ledger while locked.
struct GlanceView: View {
    static let size = CGSize(width: 340, height: 420)
    private static let latestCount = 6

    @EnvironmentObject private var popoverController: PopoverController
    @EnvironmentObject private var appLock: AppLock
    @EnvironmentObject private var feed: RelayFeed
    @EnvironmentObject private var navigation: AppNavigation

    var body: some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .onChange(of: popoverController.presentationCount, prepareForPresentation)
    }

    @ViewBuilder
    private var content: some View {
        if !popoverController.isPresented {
            Color.clear
        } else if appLock.isLocked {
            LockedView(failureMessage: appLock.failureMessage, onUnlock: requestUnlock)
        } else if feed.state == .notConfigured {
            StatusMessageView(symbol: "creditcard", message: "Finance isn't set up yet.", action: nil)
        } else {
            GlanceSummary(latestCount: Self.latestCount)
        }
    }

    private var footer: some View {
        HStack {
            Button("Open Finance", action: navigation.openMainWindow)
                .keyboardShortcut(.defaultAction)
            Spacer()
            Menu {
                Button("Settings…", action: navigation.openSettings)
                Button("Quit Finance") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(10)
    }

    private func prepareForPresentation() {
        appLock.relockIfIdle()
        guard appLock.isLocked else { return }
        requestUnlock()
    }

    private func requestUnlock() {
        Task {
            await popoverController.keepOpen(whileAwaiting: { await appLock.unlock() })
        }
    }
}

/// The current month at a glance; loads the ledger only while on screen.
private struct GlanceSummary: View {
    let latestCount: Int

    @EnvironmentObject private var ledger: TransactionLedger
    private let month = MonthSummary.month(containing: .now)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MonthTotals(month: month, summary: MonthSummary(of: ledger.entries, in: month))
                .padding(10)
            Divider()
            if latest.isEmpty {
                StatusMessageView(symbol: "tray", message: "Nothing recorded this month.", action: nil)
            } else {
                List(latest) { TransactionRow(entry: $0) }
                    .listStyle(.plain)
            }
        }
        .onAppear(perform: ledger.beginShowing)
        .onDisappear(perform: ledger.endShowing)
    }

    private var latest: [LedgerEntry] {
        Array(ledger.entries.filter { month.holds($0.occurredDate) }.prefix(latestCount))
    }
}

import SwiftUI

/// The main window: the ledger once unlocked, the setup prompt before the relay exists, and the
/// settings sheet. Renders nothing while the window is closed.
struct MainView: View {
    @EnvironmentObject private var appLock: AppLock
    @EnvironmentObject private var feed: RelayFeed
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var assistant: Assistant

    var body: some View {
        content
            .frame(minWidth: 560, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
    }

    @ViewBuilder
    private var content: some View {
        if !navigation.isWindowOpen {
            Color.clear
        } else if appLock.isLocked {
            LockedView(failureMessage: appLock.failureMessage, onUnlock: requestUnlock)
        } else {
            unlockedContent
                .sheet(isPresented: $navigation.isShowingSettings) { SettingsView() }
                .onAppear(perform: assistant.load)
        }
    }

    @ViewBuilder
    private var unlockedContent: some View {
        if feed.state == .notConfigured {
            StatusMessageView(
                symbol: "creditcard",
                message: "Bank receipts reach Finance through a small relay in your own Cloudflare account. "
                    + "Set it up once, then forward your banks' emails from Gmail.",
                action: .init(title: "Set Up…", onTap: navigation.openSettings)
            )
        } else if navigation.isShowingAssistant && assistant.isEnabled {
            HSplitView {
                TransactionListView().frame(minWidth: 420)
                AssistantPanel()
            }
        } else {
            TransactionListView()
        }
    }

    private func requestUnlock() {
        Task { await appLock.unlock() }
    }
}

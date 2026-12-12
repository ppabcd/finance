import SwiftUI

/// What the window and the menu bar glance navigate to, from wherever they are.
@MainActor
final class AppNavigation: ObservableObject {
    @Published var isShowingSettings = false
    /// False while the main window is closed, so its views drop the ledger like the popover does.
    @Published var isWindowOpen = false
    @Published var isShowingAssistant = false
    /// The month the ledger shows, which the assistant's report follows.
    @Published var month = MonthSummary.month(containing: .now)
    var onOpenMainWindow: () -> Void = {}

    func openMainWindow() {
        onOpenMainWindow()
    }

    func openSettings() {
        onOpenMainWindow()
        isShowingSettings = true
    }
}

/// The app-wide objects every view may use, made once at launch.
@MainActor
struct AppObjects {
    let appLock: AppLock
    let feed: RelayFeed
    let ledger: TransactionLedger
    let relayUpdates: RelayAutoUpdater
    let cloudflareSetup: CloudflareSetupSession
    let navigation: AppNavigation
    let assistant: Assistant
    let sync: LedgerSync
}

struct AppEnvironment: ViewModifier {
    let objects: AppObjects

    func body(content: Content) -> some View {
        content
            .environmentObject(objects.appLock)
            .environmentObject(objects.feed)
            .environmentObject(objects.ledger)
            .environmentObject(objects.relayUpdates)
            .environmentObject(objects.cloudflareSetup)
            .environmentObject(objects.navigation)
            .environmentObject(objects.assistant)
            .environmentObject(objects.sync)
            .environmentObject(objects.assistant.toolBox)
            .environmentObject(objects.assistant.hub)
    }
}

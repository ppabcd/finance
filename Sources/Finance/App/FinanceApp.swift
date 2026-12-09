import AppKit
import SwiftUI

@main
enum FinanceApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var objects: AppObjects?
    private var popoverController: PopoverController?
    private var windowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install(target: self)
        let feed = RelayFeed(vault: RelayConfigVault())
        let objects = AppObjects(
            appLock: AppLock(authenticator: DeviceOwnerAuthenticator()),
            feed: feed,
            ledger: Self.startFeed(feed),
            relayUpdates: Self.startRelayUpdates(for: feed),
            cloudflareSetup: CloudflareSetupSession(feed: feed),
            navigation: AppNavigation()
        )
        let windowController = MainWindowController(objects: objects)
        let popoverController = PopoverController()
        objects.navigation.onOpenMainWindow = { [weak windowController, weak popoverController] in
            popoverController?.dismiss()
            windowController?.show()
        }
        popoverController.showContent(
            GlanceView().modifier(AppEnvironment(objects: objects)).environmentObject(popoverController)
        )
        windowController.show()
        self.objects = objects
        self.popoverController = popoverController
        self.windowController = windowController
    }

    /// Closing the window keeps Finance in the menu bar; the Dock icon brings the window back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        windowController?.show()
        return true
    }

    @objc func showSettings(_ sender: Any?) {
        objects?.navigation.openSettings()
    }

    private static func startRelayUpdates(for feed: RelayFeed) -> RelayAutoUpdater {
        let relayUpdates = RelayAutoUpdater(feed: feed)
        Task { await relayUpdates.updateIfNeeded() }
        return relayUpdates
    }

    /// Bank receipts are recorded as they arrive, also while the app is locked or the window is closed.
    private static func startFeed(_ feed: RelayFeed) -> TransactionLedger {
        var vault: TransactionVault = EncryptedFileTransactionVault(file: EncryptedFileTransactionVault.standardFile)
        #if DEBUG
        let simulated = ReceiptSimulation.requestedFiles(in: CommandLine.arguments)
        if !simulated.isEmpty { vault = ReceiptSimulation.sandboxVault() }
        #endif
        let ledger = TransactionLedger(vault: vault)
        let inbox = TransactionInbox(ledger: ledger)
        feed.onTransactionDelivery = { inbox.receive($0, relay: $1) }
        #if DEBUG
        // A simulation stays off the relay: no Keychain prompt, no competing with the installed app.
        guard simulated.isEmpty else {
            ReceiptSimulation.deliver(simulated, to: ledger)
            return ledger
        }
        #endif
        feed.start()
        return ledger
    }
}

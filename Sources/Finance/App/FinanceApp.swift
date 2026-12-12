import AppKit
import Combine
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
    private var lockFollower: AnyCancellable?
    /// Kept for the app's lifetime: syncs the ledger again after the Mac wakes up.
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install(target: self)
        let objects = Self.makeObjects()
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
        lockFollower = Self.follow(objects.appLock, with: objects.assistant)
        wakeObserver = Self.startSync(objects.sync)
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

    @objc func importReceipts(_ sender: Any?) {
        guard let objects else { return }
        Task { await ReceiptImport.chooseAndRecord(ledger: objects.ledger, lock: objects.appLock) }
    }

    private static func makeObjects() -> AppObjects {
        let feed = RelayFeed(vault: RelayConfigVault())
        let ledger = startFeed(feed)
        let assistant = Assistant(
            store: AssistantVault(file: AssistantVault.standardFile), keys: KeychainAPIKeyStore(), ledger: ledger
        )
        ledger.onRecorded = { [weak assistant] in assistant?.ledgerDidRecord() }
        let sync = LedgerSync(ledger: ledger)
        ledger.onSaved = { [weak sync] in sync?.ledgerDidSave() }
        feed.onSyncRequested = { [weak sync] in sync?.requestSync() }
        return AppObjects(
            appLock: AppLock(authenticator: DeviceOwnerAuthenticator()),
            feed: feed,
            ledger: ledger,
            relayUpdates: startRelayUpdates(for: feed),
            cloudflareSetup: CloudflareSetupSession(feed: feed),
            navigation: AppNavigation(),
            assistant: assistant,
            sync: sync
        )
    }

    /// Syncs the ledger with the owner's other devices now, every five minutes and after a wake.
    /// A receipt simulation stays off the relay, so it doesn't sync either.
    private static func startSync(_ sync: LedgerSync) -> NSObjectProtocol? {
        #if DEBUG
        guard ReceiptSimulation.requestedFiles(in: CommandLine.arguments).isEmpty else { return nil }
        #endif
        sync.start()
        sync.syncPeriodically(every: 5 * 60)
        return NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak sync] _ in
            MainActor.assumeIsolated { sync?.start() }
        }
    }

    /// Locking drops the assistant's conversation, settings and MCP servers along with the ledger.
    private static func follow(_ appLock: AppLock, with assistant: Assistant) -> AnyCancellable {
        appLock.$isLocked.sink { [weak assistant] isLocked in
            if isLocked { assistant?.forget() }
        }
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

import SwiftUI

/// The iPhone app: the ledger and its settings. Receipts are fetched from the owner's relay while
/// the app is in the foreground; there is no background mode.
@main
struct FinanceiOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let objects = PhoneObjects.make()
    /// The Face ID sheet itself makes the scene inactive for a moment: only coming back from the
    /// background (or launching) checks the relay and asks to unlock, so a cancelled prompt isn't repeated.
    @State private var isReturning = true

    var body: some Scene {
        WindowGroup {
            PhoneRootView()
                .modifier(PhoneEnvironment(objects: objects))
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            follow(phase)
        }
    }

    private func follow(_ phase: ScenePhase) {
        switch phase {
        case .active:
            becomeActive()
        case .background:
            objects.appLock.lock()
            objects.relay.resignActive()
            isReturning = true
        default:
            break
        }
    }

    private func becomeActive() {
        guard isReturning else { return }
        isReturning = false
        Task { await objects.relay.becomeActive() }
        Task { await objects.appLock.unlock() }
    }
}

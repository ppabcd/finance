import SwiftUI

/// The lock in front of everything; behind it the ledger and settings tabs. While the app isn't
/// active a plain cover hides the amounts from the app switcher's snapshot.
struct PhoneRootView: View {
    @EnvironmentObject private var appLock: AppLock
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if appLock.isLocked {
                PhoneLockedView()
            } else {
                tabs
            }
            if scenePhase != .active {
                PrivacyCover()
            }
        }
    }

    private var tabs: some View {
        TabView {
            LedgerScreen()
                .tabItem { Label("Ledger", systemImage: "list.bullet.rectangle") }
            SettingsScreen()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
        }
    }
}

struct PhoneLockedView: View {
    @EnvironmentObject private var appLock: AppLock

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("Finance is locked").font(.title2.bold())
            Text("Unlock with Face ID or your iPhone passcode.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Unlock") { Task { await appLock.unlock() } }
                .buttonStyle(.borderedProminent)
            if let message = appLock.failureMessage {
                ErrorBanner(message: message)
            }
            Spacer()
        }
        .padding(32)
    }
}

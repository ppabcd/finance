import SwiftUI

/// The Touch ID lock and Open at Login.
struct GeneralSettingsView: View {
    @EnvironmentObject private var appLock: AppLock
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Require Touch ID to show the ledger", isOn: lockRequirementBinding)
            Text("Locks again after 5 idle minutes, on sleep, screen lock and user switch. "
                 + "Turning the lock off needs Touch ID too.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Lock Now", action: appLock.lock)
                .disabled(!appLock.requiresAuthentication)
                .controlSize(.small)
            Divider()
            Toggle("Open at Login", isOn: launchAtLoginBinding)
            Text("Receipts are recorded only while Finance runs; the relay keeps them up to 7 days meanwhile.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let message = failure ?? appLock.failureMessage { ErrorBanner(message: message) }
        }
    }

    private var lockRequirementBinding: Binding<Bool> {
        Binding(get: { appLock.requiresAuthentication }, set: changeLockRequirement)
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(get: { LaunchAtLogin.isEnabled }, set: changeLaunchAtLogin)
    }

    private func changeLockRequirement(to shouldRequire: Bool) {
        guard !shouldRequire else { return appLock.requireAuthentication() }
        Task { await appLock.stopRequiringAuthentication() }
    }

    private func changeLaunchAtLogin(to shouldLaunch: Bool) {
        do {
            try shouldLaunch ? LaunchAtLogin.enable() : LaunchAtLogin.disable()
            failure = nil
        } catch {
            failure = "Couldn't change Open at Login: \(error.localizedDescription)"
        }
    }
}

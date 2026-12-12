import SwiftUI

/// The relay connection, pairing, the lock and the ledger's categories. Gmail, Cloudflare, bank
/// choice and the assistant are set up on the Mac.
struct SettingsScreen: View {
    @EnvironmentObject private var relay: IOSRelayClient
    @EnvironmentObject private var ledger: TransactionLedger
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                RelayStatusSection()
                Section { SyncStatusRow() }
                PairingSection()
                LockSection()
                ledgerSection
                if let failure { ErrorBanner(message: failure) }
            }
            .navigationTitle("Settings")
        }
    }

    private var ledgerSection: some View {
        Section {
            NavigationLink("Categories") { CategoriesScreen() }
            Button("Read All Receipts Again", action: rereadAll)
        } header: {
            Text("Ledger")
        } footer: {
            Text("Gmail forwarding, the relay's Cloudflare setup, which banks are recorded and the assistant are set up on your Mac.")
        }
    }

    private func rereadAll() {
        do {
            try ledger.rereadAll()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

struct RelayStatusSection: View {
    @EnvironmentObject private var relay: IOSRelayClient

    var body: some View {
        Section("Relay") {
            LabeledContent("Status") {
                Label(statusText, systemImage: statusSymbol).foregroundStyle(statusColor)
            }
            if let address = relay.relayAddress { LabeledContent("Receipts address", value: address) }
            if let caughtUp = relay.lastCaughtUp {
                LabeledContent("Last checked", value: caughtUp.formatted(date: .omitted, time: .shortened))
            }
            if relay.isPaired {
                Button("Check Now") { Task { await relay.becomeActive() } }.disabled(relay.status == .checking)
            }
        }
    }

    private var statusText: String {
        switch relay.status {
        case .notPaired: "Not paired"
        case .checking: "Checking…"
        case .connected: "Connected"
        case .idle: "Paired"
        case .offline(let reason): "Offline: \(reason)"
        }
    }

    private var statusSymbol: String {
        switch relay.status {
        case .notPaired: "link.badge.plus"
        case .checking: "arrow.triangle.2.circlepath"
        case .connected, .idle: "checkmark.circle.fill"
        case .offline: "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch relay.status {
        case .connected, .idle: .green
        case .offline: .orange
        case .notPaired, .checking: .secondary
        }
    }
}

struct LockSection: View {
    @EnvironmentObject private var appLock: AppLock

    var body: some View {
        Section {
            Toggle("Require Face ID or Passcode", isOn: requirement)
            Button("Lock Now", action: appLock.lock).disabled(!appLock.requiresAuthentication)
            if let message = appLock.failureMessage { ErrorBanner(message: message) }
        } header: {
            Text("Lock")
        } footer: {
            Text("Finance locks whenever it leaves the screen. Turning the lock off asks for Face ID or your passcode first.")
        }
    }

    private var requirement: Binding<Bool> {
        Binding(
            get: { appLock.requiresAuthentication },
            set: { isRequired in
                if isRequired { return appLock.requireAuthentication() }
                Task { await appLock.stopRequiringAuthentication() }
            }
        )
    }
}

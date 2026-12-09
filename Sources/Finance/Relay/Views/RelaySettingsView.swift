import SwiftUI

/// The relay itself: its address and connection, setting it up or updating it, automatic Worker
/// updates, and disconnecting this Mac.
struct RelaySettingsView: View {
    @EnvironmentObject private var feed: RelayFeed
    @EnvironmentObject private var cloudflareSetup: CloudflareSetupSession
    @EnvironmentObject private var relayUpdates: RelayAutoUpdater
    @EnvironmentObject private var appLock: AppLock
    @State private var isConfirmingDisconnect = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if feed.state == .notConfigured {
                introduction
            } else {
                connection
                Divider()
                RelayAutoUpdateSection()
                Divider()
                maintenance
            }
            if let failure { ErrorBanner(message: failure) }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Set up the relay").font(.headline)
            Text("Finance deploys a small Email Worker into your own Cloudflare account and routes an "
                 + "address such as transaction@your-domain to it. Gmail forwards your banks' receipts there; "
                 + "the Worker checks the sender, encrypts the receipt for this Mac and passes it on. "
                 + "You need a domain on Cloudflare with Email Routing turned on, and a short-lived API token.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Set Up with Cloudflare…", action: cloudflareSetup.begin)
        }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Relay address").font(.headline)
            HStack {
                Text(feed.relayAddress ?? "").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Spacer()
                Text(stateText).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(relayUpdates.isWorkerOutdated ? "Update Relay…" : "Set Up Again…", action: cloudflareSetup.begin)
                if relayUpdates.isWorkerOutdated {
                    Text("This app carries a newer relay Worker. Updating needs only a Cloudflare API token.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)
        }
    }

    private var stateText: String {
        switch feed.state {
        case .notConfigured: "Not set up"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .offline: "Offline, retrying"
        }
    }

    private var maintenance: some View {
        HStack {
            Text("Disconnecting forgets this Mac's key. The Worker stays in Cloudflare but can't reach anyone.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if isConfirmingDisconnect {
                Button("Cancel") { isConfirmingDisconnect = false }
                Button("Disconnect", role: .destructive, action: disconnect)
            } else {
                Button("Disconnect This Mac…") { isConfirmingDisconnect = true }
            }
        }
        .controlSize(.small)
    }

    private func disconnect() {
        Task {
            guard await appLock.confirmOwner(reason: "disconnect this Mac from the relay") else { return }
            do {
                try feed.forget()
                isConfirmingDisconnect = false
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

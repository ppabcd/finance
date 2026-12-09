import SwiftUI

/// Turns automatic relay updates on (with a limited Cloudflare token) or off.
struct RelayAutoUpdateSection: View {
    @EnvironmentObject private var relayUpdates: RelayAutoUpdater
    @EnvironmentObject private var appLock: AppLock
    /// Dropped with the view: the token is never kept on screen or in memory past this form.
    @State private var apiToken = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Relay Updates").font(.headline)
            if relayUpdates.isEnabled { enabledState } else { tokenForm }
            if let problem = relayUpdates.problem {
                Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var enabledState: some View {
        HStack {
            Text("On. When an app update brings a new relay Worker, it is deployed automatically.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Turn Off", action: relayUpdates.disable).controlSize(.small)
        }
    }

    private var tokenForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Keep a limited Cloudflare API token so the relay updates itself. Give it only "
                 + "Account · Workers Scripts · Edit and Zone · Zone · Read. It stays in this Mac's Keychain.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                SecureField("Cloudflare API token", text: $apiToken).textFieldStyle(.roundedBorder)
                Button(relayUpdates.isUpdating ? "Checking…" : "Turn On", action: turnOn)
                    .disabled(apiToken.isEmpty || relayUpdates.isUpdating)
            }
            .controlSize(.small)
            if let tokensPage = CloudflareTokenGuide.tokensPageURL {
                Link("Create a token in Cloudflare", destination: tokensPage).font(.caption)
            }
        }
    }

    private func turnOn() {
        Task {
            guard await appLock.confirmOwner(reason: "keep a Cloudflare token for relay updates") else { return }
            await relayUpdates.enable(with: apiToken)
            apiToken = ""
        }
    }
}

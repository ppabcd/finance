import SwiftUI

/// The relay's domain, address and forwarding accounts, or only a token when updating an existing relay.
struct CloudflareSetupForm: View {
    @Binding var choices: CloudflareSetupChoices

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            relaySection
            Divider()
            tokenSection
        }
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
    }

    @ViewBuilder
    private var relaySection: some View {
        if choices.configuredRelayDomain != nil {
            Toggle("Start over (new domain, address or senders)", isOn: $choices.startsOver)
            note(choices.startsOver
                 ? "Starting over replaces this Mac's relay key. Receipts still waiting on the old relay are lost."
                 : "Uploads this version's relay Worker. Address, key, forwarding accounts and banks stay as they are.")
        }
        if !choices.updatesRelay { relayFields }
    }

    private var relayFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            labeled("Your domain on Cloudflare") { TextField("example.com", text: $choices.relay.domain) }
            labeled("Relay address (Gmail forwards receipts here)") {
                HStack(spacing: 2) {
                    TextField("transaction", text: $choices.relay.mailboxName).frame(width: 120)
                    Text("@\(choices.relay.domain.isEmpty ? "example.com" : choices.relay.domain)")
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            labeled("Gmail accounts that will forward receipts (change any time later)") {
                SenderListEditor(addresses: choices.relay.allowedSenders, isDisabled: false) {
                    choices.relay.allowedSenders = $0
                }
            }
        }
    }

    private var tokenSection: some View {
        labeled("Cloudflare API token") {
            VStack(alignment: .leading, spacing: 4) {
                SecureField(tokenPlaceholder, text: $choices.apiToken)
                if let expiresAt = choices.keptTokenExpiresAt {
                    note("A token is kept on this Mac until \(expiresAt.formatted(date: .omitted, time: .shortened)). Leave this empty to use it.")
                } else {
                    Toggle("Keep on this Mac for 24 hours", isOn: $choices.keepsToken).controlSize(.small)
                }
                SetupGuideView(guide: CloudflareTokenGuide.guide(for: choices.scope))
            }
        }
    }

    private var tokenPlaceholder: String {
        choices.keptTokenExpiresAt == nil ? "Used for this setup only, unless kept below" : "Kept token (or paste a new one)"
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func labeled(_ title: String, @ViewBuilder field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            field()
        }
    }
}

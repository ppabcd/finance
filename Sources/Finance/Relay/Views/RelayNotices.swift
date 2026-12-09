import SwiftUI

/// Above the ledger: Gmail's forwarding confirmation while it is fresh, an offline relay, and a
/// relay Worker older than the one this app carries.
struct RelayNotices: View {
    @EnvironmentObject private var feed: RelayFeed
    @EnvironmentObject private var relayUpdates: RelayAutoUpdater
    @EnvironmentObject private var navigation: AppNavigation

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                ForEach(feed.activeConfirmations(at: context.date)) { confirmation in
                    notice { ConfirmationRow(confirmation: confirmation) }
                }
            }
            if case .offline(let reason) = feed.state {
                notice { Label("Relay offline, retrying: \(reason)", systemImage: "wifi.exclamationmark").font(.caption) }
            }
            if relayUpdates.isWorkerOutdated, !relayUpdates.isUpdating {
                notice { outdatedRelay }
            }
        }
    }

    private var outdatedRelay: some View {
        HStack {
            Text("This app carries a newer relay Worker.").font(.caption)
            Spacer()
            Button("Update Relay…", action: navigation.openSettings).controlSize(.small)
        }
    }

    private func notice(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            content().padding(.horizontal, 14).padding(.vertical, 6)
            Divider()
        }
        .background(.yellow.opacity(0.08))
    }
}

/// Gmail's forwarding confirmation: the code to type into Gmail, or its one-click link.
struct ConfirmationRow: View {
    let confirmation: GmailConfirmation

    @EnvironmentObject private var feed: RelayFeed

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "envelope.badge").foregroundStyle(.secondary)
            Text("Gmail forwarding confirmation").font(.callout)
            if let code = confirmation.code {
                Text(code).font(.system(.callout, design: .monospaced).weight(.semibold)).textSelection(.enabled)
                Button("Copy") { copyPlain(code) }.controlSize(.small)
            }
            Spacer()
            if let link = confirmation.link {
                Link("Open Link", destination: link).font(.caption)
            }
            Button { feed.dismiss(confirmation) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Dismiss")
        }
    }

    /// The confirmation code only confirms a forwarding address, so the regular clipboard is fine.
    private func copyPlain(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

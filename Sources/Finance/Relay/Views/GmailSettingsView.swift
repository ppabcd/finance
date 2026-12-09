import SwiftUI
import UniformTypeIdentifiers

/// What to do in Gmail: which accounts may forward, adding the relay address as a forwarding
/// address (with Gmail's confirmation shown here), and the filter that forwards the chosen banks.
struct GmailSettingsView: View {
    private static let gmailForwardingURL = URL(string: "https://mail.google.com/mail/u/0/#settings/fwdandpop")
    private static let gmailFiltersURL = URL(string: "https://mail.google.com/mail/u/0/#settings/filters")
    private static let filterFilename = "finance-gmail-filter.xml"

    @EnvironmentObject private var feed: RelayFeed
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RelaySendersSection()
            Divider()
            forwardingSteps
            Divider()
            filterStep
            if let failure { ErrorBanner(message: failure) }
        }
    }

    private var forwardingSteps: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Forwarding address").font(.headline)
            HStack {
                Text(feed.relayAddress ?? "").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Spacer()
                Button("Copy") { copyPlain(feed.relayAddress ?? "") }.controlSize(.small)
            }
            step("1. In each account above, add this address as a forwarding address.", link: ("Open Forwarding", Self.gmailForwardingURL))
            step("2. Gmail mails a confirmation to it. It appears below (and above the ledger) for 10 minutes: "
                 + "enter the code in Gmail, or open the link.", link: nil)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let active = feed.activeConfirmations(at: context.date)
                if active.isEmpty {
                    Text("No confirmation received yet.").font(.caption).foregroundStyle(.tertiary)
                }
                ForEach(active) { ConfirmationRow(confirmation: $0) }
            }
        }
    }

    private var filterStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gmail filter").font(.headline)
            step("3. Once confirmed, choose your banks (Banks tab), save the filter file and import it: "
                 + "Filters → Import filters → choose the file → Open file → Create filters.", link: ("Open Filters", Self.gmailFiltersURL))
            Button("Save Gmail Filter File…") { Task { await saveFilterFile() } }
                .controlSize(.small)
        }
    }

    private func step(_ text: String, link: (String, URL?)?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let link, let url = link.1 { Link(link.0, destination: url).font(.caption) }
        }
    }

    /// Gmail only keeps the forward action for an address it has already confirmed (step 2).
    private func saveFilterFile() async {
        do {
            guard let config = try feed.currentConfig() else { throw RelayError.notConfigured }
            let senders = try await RelaySenders(config: config, path: RelaySenders.transactionSendersPath).current()
            guard !senders.isEmpty else { return failure = "Choose at least one bank in the Banks tab first." }
            let filter = TransactionSources.gmailFilter(senders: senders, address: config.relayAddress)
            try write(GmailFilterFile.contents(for: filter))
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func write(_ contents: String) throws {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.filterFilename
        panel.allowedContentTypes = [.xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try contents.write(to: url, atomically: true, encoding: .utf8)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// An address isn't a secret, so the regular clipboard is fine.
    private func copyPlain(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

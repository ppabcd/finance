import SwiftUI

/// Which banks' receipts are recorded: the choice becomes the relay's transaction sender list, and
/// the Gmail filter (Gmail settings) forwards exactly those senders.
struct TransactionBanksView: View {
    @EnvironmentObject private var feed: RelayFeed
    @State private var sources: [ReceiptSource] = []
    @State private var chosen: Set<String> = []
    @State private var isBusy = true
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Record receipts from").font(.headline)
                if isBusy { ProgressView().controlSize(.mini) }
            }
            ForEach(sources) { source in
                Toggle(isOn: binding(for: source)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(source.name) · \(source.country.uppercased())").font(.callout)
                        Text(source.senders.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(isBusy)
            Text("After changing banks, save the Gmail filter file again (Gmail tab) and import it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let failure { ErrorBanner(message: failure) }
        }
        .task { await load() }
    }

    private func binding(for source: ReceiptSource) -> Binding<Bool> {
        Binding(
            get: { chosen.contains(source.id) },
            set: { isOn in
                var updated = chosen
                if isOn { updated.insert(source.id) } else { updated.remove(source.id) }
                Task { await save(updated) }
            }
        )
    }

    private func load() async {
        sources = TransactionSources.available(from: TemplateLibrary.bundledFolder.map(TemplateLibrary.templates(in:)) ?? [])
        do {
            chosen = TransactionSources.chosen(sources, relayList: try await relaySenders().current())
        } catch {
            failure = error.localizedDescription
        }
        isBusy = false
    }

    private func save(_ updated: Set<String>) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let list = try await relaySenders().replace(with: TransactionSources.senders(of: sources, chosen: updated))
            chosen = TransactionSources.chosen(sources, relayList: list)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func relaySenders() throws -> RelaySenders {
        guard let config = try feed.currentConfig() else { throw RelayError.notConfigured }
        return RelaySenders(config: config, path: RelaySenders.transactionSendersPath)
    }
}

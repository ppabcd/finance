import SwiftUI

/// Add/remove list of sender addresses. `onChange` gets each new list; throwing keeps the old one.
struct SenderListEditor: View {
    let addresses: [String]
    let isDisabled: Bool
    let onChange: ([String]) async throws -> Void

    @State private var draft = ""
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(addresses, id: \.self) { address in
                HStack {
                    Text(address).font(.callout).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { update { try SenderList.removing(address, from: addresses) } } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Stop accepting mail from \(address)")
                }
            }
            addRow
            if let failure { ErrorBanner(message: failure) }
        }
        .disabled(isDisabled)
    }

    private var addRow: some View {
        HStack {
            TextField(addresses.isEmpty ? "you@gmail.com" : "another@example.com", text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit(addDraft)
            Button("Add", action: addDraft)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func addDraft() {
        let text = draft
        update { try SenderList.adding(text, to: addresses) }
        draft = ""
    }

    private func update(_ change: () throws -> [String]) {
        do {
            let updated = try change()
            failure = nil
            Task { await apply(updated) }
        } catch {
            failure = error.localizedDescription
        }
    }

    private func apply(_ updated: [String]) async {
        do {
            try await onChange(updated)
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The relay's forwarding-account list: loads on appear, saves every change right away.
struct RelaySendersSection: View {
    @EnvironmentObject private var feed: RelayFeed
    @State private var addresses: [String] = []
    @State private var isBusy = true
    @State private var loadFailure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Gmail accounts that forward receipts").font(.headline)
                if isBusy { ProgressView().controlSize(.mini) }
            }
            if let loadFailure {
                ErrorBanner(message: loadFailure)
            } else {
                SenderListEditor(addresses: addresses, isDisabled: isBusy, onChange: save)
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            addresses = try await relaySenders().current()
        } catch {
            loadFailure = error.localizedDescription
        }
        isBusy = false
    }

    private func save(_ updated: [String]) async throws {
        isBusy = true
        defer { isBusy = false }
        addresses = try await relaySenders().replace(with: updated)
    }

    private func relaySenders() throws -> RelaySenders {
        guard let config = try feed.currentConfig() else { throw RelayError.notConfigured }
        return RelaySenders(config: config)
    }
}

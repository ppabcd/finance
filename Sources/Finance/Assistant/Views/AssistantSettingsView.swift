import SwiftUI

/// Turning the assistant on, its models in priority order, and what it may do on its own.
struct AssistantSettingsView: View {
    @EnvironmentObject private var assistant: Assistant
    @State private var editing: ModelChoice?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Use the assistant", isOn: binding(\.isEnabled))
            Text("Ask about your spending, get monthly reports, categorize transactions and read receipts "
                 + "no template knows. Off until you turn it on.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if assistant.isEnabled {
                Divider()
                modelList
                Divider()
                automation
                privacyNote
            }
            if let failure = assistant.failure { ErrorBanner(message: failure) }
        }
        .onAppear(perform: assistant.load)
        .sheet(item: $editing) { ModelChoiceEditor(choice: $0) }
    }

    private var modelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Models, in priority order").font(.headline)
            Text("The first answers. If it can't (quota used up, rate limit, refused key, outage, no network), "
                 + "the next one tries, and so on.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(assistant.settings.models.enumerated()), id: \.element.id) { index, choice in
                ModelChoiceRow(choice: choice, rank: index + 1, onEdit: { editing = choice })
            }
            Button("Add Model…") { editing = ModelChoice(kind: .anthropic, model: ModelProviderKind.anthropic.suggestedModel) }
                .controlSize(.small)
        }
    }

    private var automation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("On its own").font(.headline)
            Toggle("Categorize new transactions as they arrive", isOn: binding(\.features.categorizesNewTransactions))
            Toggle("Read receipts no template can read", isOn: binding(\.features.readsUnknownReceipts))
            Text("These run only while Finance is unlocked. Readings by a model are marked for review.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var privacyNote: some View {
        Text("Apple Intelligence and Ollama stay on this Mac. Any other provider receives what a request needs: "
             + "amounts, dates, kinds, categories and counterparty names, and for unread receipts the email text. "
             + "Long numbers (accounts, cards, phones) are cut to their last four digits first. API keys stay in "
             + "the Keychain; settings and the conversation are encrypted on disk.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func binding<Value>(_ path: WritableKeyPath<AssistantSettings, Value>) -> Binding<Value> {
        Binding(get: { assistant.settings[keyPath: path] }, set: { value in assistant.update { $0[keyPath: path] = value } })
    }
}

/// One model in the list, with moving and removing.
struct ModelChoiceRow: View {
    let choice: ModelChoice
    let rank: Int
    let onEdit: () -> Void
    @EnvironmentObject private var assistant: Assistant

    var body: some View {
        HStack(spacing: 8) {
            Text("\(rank).").monospacedDigit().foregroundStyle(.secondary)
            Image(systemName: choice.kind.staysOnThisMac ? "lock.laptopcomputer" : "cloud")
                .help(choice.kind.staysOnThisMac ? "Runs on this Mac" : "Sends requests to the provider")
            Text(choice.displayName).lineLimit(1)
            Spacer()
            Button(action: { move(by: -1) }) { Image(systemName: "chevron.up") }.disabled(rank == 1)
            Button(action: { move(by: 1) }) { Image(systemName: "chevron.down") }
                .disabled(rank == assistant.settings.models.count)
            Button("Edit…", action: onEdit)
            Button(role: .destructive, action: remove) { Image(systemName: "trash") }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }

    private func move(by offset: Int) {
        assistant.update { settings in
            guard let index = settings.models.firstIndex(where: { $0.id == choice.id }) else { return }
            let target = index + offset
            guard settings.models.indices.contains(target) else { return }
            settings.models.swapAt(index, target)
        }
    }

    private func remove() {
        try? assistant.keys.remove(for: choice)
        assistant.update { $0.models.removeAll { $0.id == choice.id } }
    }
}

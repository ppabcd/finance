import SwiftUI

/// Adds or changes one model of the priority list. The API key is typed here only, saved to the
/// Keychain, and never shown again: the field only says whether one is saved.
struct ModelChoiceEditor: View {
    @EnvironmentObject private var assistant: Assistant
    @Environment(\.dismiss) private var dismiss
    @State private var choice: ModelChoice
    @State private var newKey = ""
    @State private var hasSavedKey = false
    @State private var failure: String?

    init(choice: ModelChoice) {
        _choice = State(initialValue: choice)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isNew ? "Add Model" : "Edit Model").font(.headline)
            Form {
                Picker("Provider", selection: $choice.kind) {
                    ForEach(ModelProviderKind.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: choice.kind) { _, kind in choice.model = kind.suggestedModel }
                TextField("Label", text: $choice.label, prompt: Text("Optional, e.g. Claude (work key)"))
                if choice.kind != .appleIntelligence {
                    TextField("Model", text: $choice.model, prompt: Text(modelPrompt))
                }
                if choice.kind.hasEditableBaseURL {
                    TextField("Base URL", text: $choice.baseURL, prompt: Text(choice.kind.defaultBaseURL.isEmpty ? "https://…/v1" : choice.kind.defaultBaseURL))
                }
                if choice.kind.acceptsAPIKey { keyField }
            }
            note
            if let failure { ErrorBanner(message: failure) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button(isNew ? "Add" : "Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 460)
        .onAppear(perform: refreshKeyState)
    }

    private var keyField: some View {
        HStack {
            SecureField("API key", text: $newKey, prompt: Text(hasSavedKey ? "Saved · type to replace" : "Paste the key here"))
            if hasSavedKey {
                Button("Remove", role: .destructive, action: removeKey).controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var note: some View {
        if choice.kind == .appleIntelligence {
            Text(AppleIntelligenceClient.availability ?? "Apple Intelligence is ready. Nothing leaves this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        } else if choice.kind == .anthropic {
            Text("Get a key at console.anthropic.com. Claude models fall back to another Claude model on their own "
                 + "when one declines a request.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var isNew: Bool {
        !assistant.settings.models.contains { $0.id == choice.id }
    }

    private var modelPrompt: String {
        switch choice.kind {
        case .ollama: "e.g. llama3.2"
        case .openRouter: "e.g. anthropic/claude-opus-5-5"
        default: choice.kind.suggestedModel.isEmpty ? "The provider's model id" : choice.kind.suggestedModel
        }
    }

    private func save() {
        do {
            let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { try assistant.keys.save(key, for: choice) }
            newKey = ""
            let saved = choice
            assistant.update { settings in
                if let index = settings.models.firstIndex(where: { $0.id == saved.id }) {
                    settings.models[index] = saved
                } else {
                    settings.models.append(saved)
                }
            }
            dismiss()
        } catch {
            failure = "Couldn't save the key: \(error.localizedDescription)"
        }
    }

    private func removeKey() {
        do {
            try assistant.keys.remove(for: choice)
            refreshKeyState()
        } catch {
            failure = error.localizedDescription
        }
    }

    private func refreshKeyState() {
        hasSavedKey = ((try? assistant.keys.key(for: choice)) ?? nil) != nil
    }
}

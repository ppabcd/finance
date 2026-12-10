import Foundation

/// The assistant: its sealed settings and conversation, the models in priority order, and the
/// tools they may use. Everything is dropped from memory when the app locks.
@MainActor
final class Assistant: ObservableObject {
    private static let historyTurns = 12

    @Published private(set) var contents: AssistantContents?
    @Published private(set) var isWorking = false
    /// When the job under way began, for the panel's elapsed time.
    @Published private(set) var startedWorking: Date?
    /// A long job's progress, e.g. "Categorizing: 120 done, 80 to go".
    @Published var progress: String?
    @Published private(set) var failure: String?
    let toolBox = ToolBox()
    let hub = MCPHub()

    private let store: AssistantStore
    let keys: APIKeyStore
    let ledger: TransactionLedger
    private var work: Task<Void, Never>?

    init(store: AssistantStore, keys: APIKeyStore, ledger: TransactionLedger) {
        self.store = store
        self.keys = keys
        self.ledger = ledger
        toolBox.onAlwaysAllow = { [weak self] tool in self?.update { $0.preapprovedTools.insert(tool.name) } }
    }

    var settings: AssistantSettings {
        contents?.settings ?? AssistantSettings()
    }

    var isEnabled: Bool {
        settings.isEnabled
    }

    func load() {
        guard contents == nil else { return }
        do {
            contents = try store.loadContents()
            failure = nil
        } catch {
            failure = "The assistant's file couldn't be opened: \(error.localizedDescription)"
        }
    }

    /// On lock: stop any answer, close MCP servers, and drop the conversation from memory.
    func forget() {
        work?.cancel()
        toolBox.cancelPending()
        hub.disconnectAll()
        contents = nil
        isWorking = false
    }

    /// Stops the answer or job under way; nothing it hadn't finished is kept.
    func stop() {
        work?.cancel()
        toolBox.cancelPending()
        isWorking = false
        startedWorking = nil
        progress = nil
    }

    func update(_ edit: (inout AssistantSettings) -> Void) {
        change { edit(&$0.settings) }
    }

    /// Empties the conversation, stopping an answer under way so it can't land in the cleared chat.
    func clearConversation() {
        if isWorking { stop() }
        change { $0.conversation = [] }
    }

    func removeReport(for month: DateInterval) {
        change {
            $0.reports[MonthKey.key(for: month)] = nil
            $0.reportVisuals[MonthKey.key(for: month)] = nil
        }
    }

    func send(_ message: String) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isWorking else { return }
        let history = ConversationTurn.turns(from: contents?.conversation ?? [], last: Self.historyTurns)
        append(ChatEntry(role: .owner, text: text))
        startJob { assistant in
            let request = ConversationRequest(
                instructions: AssistantInstructions.conversation(categories: assistant.ledger.categories),
                history: history, message: text
            )
            let answer = try await assistant.converse(request)
            assistant.append(ChatEntry(role: .assistant, text: answer.text))
        }
    }

    /// Writes the month's report; tables and charts the model draws are kept with it, not in the chat.
    func writeReport(for month: DateInterval) {
        let key = MonthKey.key(for: month)
        startJob { assistant in
            let request = ConversationRequest(
                instructions: AssistantInstructions.conversation(categories: assistant.ledger.categories),
                history: [], message: AssistantInstructions.monthlyReport(for: key)
            )
            var visuals: [AssistantVisual] = []
            let answer = try await assistant.converse(request) { visuals.append($0) }
            assistant.change {
                $0.reports[key] = answer.text
                $0.reportVisuals[key] = visuals.isEmpty ? nil : visuals
            }
        }
    }

    func reportVisuals(for month: DateInterval) -> [AssistantVisual] {
        contents?.reportVisuals[MonthKey.key(for: month)] ?? []
    }

    func report(for month: DateInterval) -> String? {
        contents?.reports[MonthKey.key(for: month)]
    }

    /// Starts a job, one at a time; its failure shows in the conversation.
    func startJob(_ job: @escaping (Assistant) async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        startedWorking = Date()
        work = Task { [weak self] in
            guard let self else { return }
            do {
                try await job(self)
                failure = nil
            } catch is CancellationError {
            } catch {
                append(ChatEntry(role: .activity, text: error.localizedDescription))
            }
            guard !Task.isCancelled else { return }
            isWorking = false
            startedWorking = nil
            progress = nil
        }
    }

    var models: PriorityClient {
        ModelRoster(keys: keys).priorityClient(for: settings.models)
    }

    /// Answers with every tool. What the display tools draw goes to `show`, or else into the chat.
    private func converse(_ request: ConversationRequest, show: ((AssistantVisual) -> Void)? = nil) async throws -> PriorityClient.Answer {
        let display = DisplayTools { [weak self] visual in
            if let show { return show(visual) }
            self?.append(ChatEntry(role: .visual, text: visual.title, visual: visual))
        }
        let sources: [ToolSource] = [LedgerTools(ledger: ledger), display] + (await hub.sources(for: settings.mcpServers))
        toolBox.use(sources, preapproved: settings.preapprovedTools)
        let answer = try await models.converse(request, tools: toolBox)
        noteActivity(of: answer)
        return answer
    }

    private func noteActivity(of answer: PriorityClient.Answer) {
        for skipped in answer.skipped { append(ChatEntry(role: .activity, text: "Skipped \(skipped)")) }
        let used = toolBox.usedTools
        let tools = used.isEmpty ? "" : " · used " + Array(Set(used)).sorted().joined(separator: ", ")
        append(ChatEntry(role: .activity, text: "Answered by \(answer.answeredBy)\(tools)"))
    }

    func append(_ entry: ChatEntry) {
        change { $0.conversation.append(entry) }
    }

    private func change(_ edit: (inout AssistantContents) -> Void) {
        load()
        guard var updated = contents else { return }
        edit(&updated)
        do {
            try store.saveContents(updated)
            contents = updated
        } catch {
            failure = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

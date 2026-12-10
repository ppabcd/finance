import Foundation

/// Categories and receipt readings, on request or (when the owner turned them on) as receipts
/// arrive. Automatic jobs run only while the app is unlocked and the assistant's file is open.
extension Assistant {
    private static let receiptsPerRun = 10

    func categorizeUncategorized() {
        startJob { assistant in
            let contents = try assistant.ledger.storedContents()
            let waiting = contents.entries.filter { $0.transaction != nil && $0.category == nil && !$0.isOwnTransfer }
            guard !waiting.isEmpty else {
                return assistant.append(ChatEntry(role: .activity, text: "Every transaction already has a category."))
            }
            let tasks = AssistantTasks(models: assistant.models)
            let chosen = try await tasks.categories(for: waiting, from: contents.categoryNames)
            for (id, category) in chosen { try assistant.ledger.setCategory(category, forEntryID: id) }
            let more = waiting.count > AssistantTasks.categoryBatch ? " Run it again for the rest." : ""
            assistant.append(ChatEntry(role: .activity, text: "Categorized \(chosen.count) transactions.\(more)"))
        }
    }

    func readUnreadReceipts() {
        startJob { assistant in
            let unread = try assistant.ledger.storedContents().entries
                .filter { $0.transaction == nil && $0.assistantFoundNothing != true }
            guard !unread.isEmpty else {
                return assistant.append(ChatEntry(role: .activity, text: "There are no unread receipts."))
            }
            var read = 0
            for entry in unread.prefix(Self.receiptsPerRun) where try await assistant.read(entry) {
                read += 1
            }
            let tried = min(unread.count, Self.receiptsPerRun)
            let note = "Read \(read) of \(tried) unread receipts; readings are marked for review."
            assistant.append(ChatEntry(role: .activity, text: note))
        }
    }

    func readReceipt(_ entry: LedgerEntry) {
        startJob { assistant in
            let found = try await assistant.read(entry)
            let subject = entry.receipt.subject
            let note = found ? "Read “\(subject)”; it's marked for review." : "The model found no transaction in “\(subject)”."
            assistant.append(ChatEntry(role: .activity, text: note))
        }
    }

    /// Called after a receipt is recorded.
    func ledgerDidRecord() {
        guard contents != nil, isEnabled, !isWorking else { return }
        if settings.features.readsUnknownReceipts {
            return readUnreadReceipts()
        }
        if settings.features.categorizesNewTransactions { categorizeUncategorized() }
    }

    private func read(_ entry: LedgerEntry) async throws -> Bool {
        guard let transaction = try await AssistantTasks(models: models).reading(of: entry.receipt) else {
            try ledger.noteAssistantFoundNothing(forEntryID: entry.id)
            return false
        }
        try ledger.setAssistantReading(transaction, forEntryID: entry.id)
        return true
    }
}

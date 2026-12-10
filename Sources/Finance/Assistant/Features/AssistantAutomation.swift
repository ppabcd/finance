import Foundation

/// Categories and receipt readings, on request or (when the owner turned them on) as receipts
/// arrive. Automatic jobs run only while the app is unlocked and the assistant's file is open.
extension Assistant {
    /// Categorizes every transaction without a category, a batch per model call, until none are
    /// left. Ones the model leaves out aren't asked about again in this run; Stop ends it at once.
    /// Automatic runs (a receipt arrived) do one batch, so a backlog never runs up model calls unasked.
    func categorizeUncategorized() {
        categorize(untilDone: true)
    }

    private func categorize(untilDone: Bool) {
        startJob { assistant in
            var skipped: Set<String> = []
            var done = 0
            while true {
                let contents = try assistant.ledger.storedContents()
                let waiting = contents.entries.filter {
                    $0.transaction != nil && $0.category == nil && !$0.isOwnTransfer && !skipped.contains($0.id)
                }
                guard !waiting.isEmpty else { break }
                assistant.progress = "Categorizing: \(done) done, \(waiting.count) to go"
                let batch = Array(waiting.prefix(AssistantTasks.categoryBatch))
                let chosen = try await AssistantTasks(models: assistant.models).categories(for: batch, from: contents.categoryNames)
                try Task.checkCancellation()
                for (id, category) in chosen { try assistant.ledger.setCategory(category, forEntryID: id) }
                done += chosen.count
                skipped.formUnion(batch.map(\.id).filter { chosen[$0] == nil })
                if !untilDone { break }
            }
            let left = skipped.isEmpty ? "" : " The model couldn't place \(skipped.count); set those by hand."
            let note = done == 0 && skipped.isEmpty ? "Every transaction already has a category." : "Categorized \(done) transactions.\(left)"
            assistant.append(ChatEntry(role: .activity, text: note))
        }
    }

    /// Reads every receipt no template could read, one model call each, until none are left (or
    /// `limit`, for automatic runs).
    func readUnreadReceipts(limit: Int = .max) {
        startJob { assistant in
            let unread = try assistant.ledger.storedContents().entries
                .filter { $0.transaction == nil && $0.assistantFoundNothing != true }
                .prefix(limit).map { $0 }
            guard !unread.isEmpty else {
                return assistant.append(ChatEntry(role: .activity, text: "There are no unread receipts."))
            }
            var read = 0
            for (index, entry) in unread.enumerated() {
                assistant.progress = "Reading receipts: \(index) of \(unread.count)"
                if try await assistant.read(entry) { read += 1 }
                try Task.checkCancellation()
            }
            let note = "Read \(read) of \(unread.count) unread receipts; readings are marked for review."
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
            return readUnreadReceipts(limit: 3)
        }
        if settings.features.categorizesNewTransactions { categorize(untilDone: false) }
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

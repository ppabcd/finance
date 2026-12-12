import Foundation

/// The owner's recorded transactions. Receipts can arrive any time, also while the app is locked,
/// so `record` works without the list being on screen. The list itself is kept in memory only
/// while a view shows it: the main window and the menu bar glance each call `beginShowing` on
/// appear and `endShowing` on disappear, and the list is dropped when neither shows it.
@MainActor
final class TransactionLedger: ObservableObject, SyncedLedger {
    @Published private(set) var entries: [LedgerEntry] = []
    @Published private(set) var ownAccounts: [OwnAccount] = []
    @Published private(set) var categories: [String] = SpendingCategory.defaults
    @Published private(set) var loadError: String?

    /// Told after a new receipt is stored, e.g. so the assistant can categorize it.
    var onRecorded: () -> Void = {}
    /// Told after every save of a local change, so sync can push it; not after `applySynced`.
    var onSaved: () -> Void = {}
    private let vault: TransactionVault
    private let makeReader: () -> TransactionReader
    private var isShowing = false
    private var viewerCount = 0

    init(vault: TransactionVault, makeReader: @escaping () -> TransactionReader = { .standard() }) {
        self.vault = vault
        self.makeReader = makeReader
    }

    func reload() {
        do {
            isShowing = true
            show(try vault.loadContents())
            loadError = nil
        } catch {
            entries = []
            loadError = error.localizedDescription
        }
    }

    func beginShowing() {
        viewerCount += 1
        reload()
    }

    func endShowing() {
        viewerCount = max(0, viewerCount - 1)
        if viewerCount == 0 { forget() }
    }

    func forget() {
        entries = []
        ownAccounts = []
        isShowing = false
    }

    /// Reads and stores one receipt. Returns false when it was already stored (same delivery, or the
    /// same bank reference and amount arriving again), so the caller can still acknowledge it.
    @discardableResult
    func record(_ receipt: SealedReceipt, deliveryID: String) throws -> Bool {
        let added = try recordAll([(receipt, deliveryID)])
        if added > 0 { onRecorded() }
        return added == 1
    }

    /// Records many receipts with one read and one write of the ledger, e.g. an import. Returns how
    /// many were new. Doesn't call onRecorded: an import shouldn't start the assistant on all of them.
    func recordAll(_ receipts: [(receipt: SealedReceipt, deliveryID: String)]) throws -> Int {
        var contents = try vault.loadContents()
        let reader = makeReader()
        var added = 0
        for (receipt, deliveryID) in receipts {
            let transaction = reader.transaction(from: VerifiedEmail(receipt: receipt))
            let entry = LedgerEntry(id: deliveryID, receipt: receipt, transaction: transaction).applying(contents.ownAccounts)
            guard !contents.entries.contains(where: { $0.id == deliveryID || $0.duplicates(entry) }) else { continue }
            contents.entries.append(entry)
            added += 1
        }
        guard added > 0 else { return 0 }
        try save(contents)
        return added
    }

    /// Reads every stored receipt again, e.g. after a template was added or fixed. The owner's
    /// markings stay.
    func rereadAll() throws {
        let reader = makeReader()
        try change { contents in
            contents.entries = contents.entries.map { entry in
                var reread = entry
                let templateReading = reader.transaction(from: VerifiedEmail(receipt: entry.receipt))
                // A reading the assistant made stays until a template can read the receipt itself.
                reread.transaction = templateReading ?? entry.transaction.flatMap { $0.isAssistantReading ? $0 : nil }
                return reread.applying(contents.ownAccounts)
            }
        }
    }

    /// The stored contents, also while no view shows the list (for the assistant's tools).
    func storedContents() throws -> LedgerContents {
        try vault.loadContents()
    }

    /// Adds, renames, removes or reorders categories; entries follow a rename and lose a removed one.
    func editCategories(_ edit: (inout LedgerContents) throws -> Void) throws {
        try change(edit)
    }

    func setCategory(_ category: String?, forEntryID id: String) throws {
        try edit(id: id) { $0.category = category }
    }

    func noteAssistantFoundNothing(forEntryID id: String) throws {
        try edit(id: id) { $0.assistantFoundNothing = true }
    }

    /// Stores what the assistant read from a receipt no template could read.
    func setAssistantReading(_ transaction: Transaction, forEntryID id: String) throws {
        try change { contents in
            guard let index = contents.entries.firstIndex(where: { $0.id == id }) else { return }
            contents.entries[index].transaction = transaction
            contents.entries[index] = contents.entries[index].applying(contents.ownAccounts)
        }
    }

    func delete(_ entry: LedgerEntry) throws {
        try change { $0.entries.removeAll { $0.id == entry.id } }
    }

    /// Money moved between the owner's own accounts, at `bank` if the owner named it: neither
    /// spending nor income.
    func markOwnTransfer(_ entry: LedgerEntry, toBank bank: String?) throws {
        try edit(entry) { marked in
            marked.marking = .marked
            marked.ownBank = bank
        }
    }

    func unmarkOwnTransfer(_ entry: LedgerEntry) throws {
        try edit(entry) { unmarked in
            unmarked.marking = .notOwn
            unmarked.ownBank = nil
        }
    }

    /// Remembers the entry's counterparty as the owner's own account, for this and later receipts.
    func rememberOwnAccount(of entry: LedgerEntry) throws {
        guard let account = OwnAccount(of: entry) else { return }
        try change { contents in
            if !contents.ownAccounts.contains(account) { contents.ownAccounts.append(account) }
            contents.entries = contents.entries.map { $0.forgettingNotOwn(for: account).applying(contents.ownAccounts) }
        }
    }

    func forgetOwnAccount(_ account: OwnAccount) throws {
        try change { contents in
            contents.ownAccounts.removeAll { $0 == account }
            contents.entries = contents.entries.map { $0.applying(contents.ownAccounts) }
        }
    }

    func ownAccount(matching entry: LedgerEntry) -> OwnAccount? {
        guard let transaction = entry.transaction else { return nil }
        return ownAccounts.first { $0.matches(transaction) }
    }

    private func edit(_ entry: LedgerEntry, _ update: (inout LedgerEntry) -> Void) throws {
        try edit(id: entry.id, update)
    }

    private func edit(id: String, _ update: (inout LedgerEntry) -> Void) throws {
        try change { contents in
            guard let index = contents.entries.firstIndex(where: { $0.id == id }) else { return }
            update(&contents.entries[index])
        }
    }

    private func change(_ edit: (inout LedgerContents) throws -> Void) throws {
        var contents = try vault.loadContents()
        try edit(&contents)
        try save(contents)
    }

    /// Stores contents merged from the owner's other devices. Doesn't tell `onSaved`, so what sync
    /// brought in isn't pushed straight back.
    func applySynced(_ contents: LedgerContents) throws {
        try vault.saveContents(contents)
        if isShowing { show(contents) }
    }

    private func save(_ contents: LedgerContents) throws {
        try applySynced(contents)
        onSaved()
    }

    private func show(_ contents: LedgerContents) {
        entries = contents.entries.sorted { $0.occurredDate > $1.occurredDate }
        ownAccounts = contents.ownAccounts
        categories = contents.categoryNames
    }
}

private extension LedgerEntry {
    /// Remembering an account undoes an earlier "not mine" on the entries it matches.
    func forgettingNotOwn(for account: OwnAccount) -> LedgerEntry {
        guard marking == .notOwn, let transaction, account.matches(transaction) else { return self }
        var updated = self
        updated.marking = nil
        return updated
    }

    /// The same receipt forwarded twice: same reading source, bank reference and amount.
    func duplicates(_ other: LedgerEntry) -> Bool {
        guard let mine = transaction, let theirs = other.transaction, let reference = mine.reference else { return false }
        return mine.source == theirs.source && reference == theirs.reference && mine.amount == theirs.amount
    }
}

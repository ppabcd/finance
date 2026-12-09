import Foundation

/// The owner's recorded transactions. Receipts can arrive any time, also while the app is locked,
/// so `record` works without the list being on screen. The list itself is kept in memory only
/// while a view shows it: the main window and the menu bar glance each call `beginShowing` on
/// appear and `endShowing` on disappear, and the list is dropped when neither shows it.
@MainActor
final class TransactionLedger: ObservableObject {
    @Published private(set) var entries: [LedgerEntry] = []
    @Published private(set) var ownAccounts: [OwnAccount] = []
    @Published private(set) var loadError: String?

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
        var contents = try vault.loadContents()
        let transaction = makeReader().transaction(from: VerifiedEmail(receipt: receipt))
        let entry = LedgerEntry(id: deliveryID, receipt: receipt, transaction: transaction).applying(contents.ownAccounts)
        guard !contents.entries.contains(where: { $0.id == deliveryID || $0.duplicates(entry) }) else { return false }
        contents.entries.append(entry)
        try save(contents)
        return true
    }

    /// Reads every stored receipt again, e.g. after a template was added or fixed. The owner's
    /// markings stay.
    func rereadAll() throws {
        let reader = makeReader()
        try change { contents in
            contents.entries = contents.entries.map { entry in
                var reread = entry
                reread.transaction = reader.transaction(from: VerifiedEmail(receipt: entry.receipt))
                return reread.applying(contents.ownAccounts)
            }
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
        try change { contents in
            guard let index = contents.entries.firstIndex(where: { $0.id == entry.id }) else { return }
            update(&contents.entries[index])
        }
    }

    private func change(_ edit: (inout LedgerContents) -> Void) throws {
        var contents = try vault.loadContents()
        edit(&contents)
        try save(contents)
    }

    private func save(_ contents: LedgerContents) throws {
        try vault.saveContents(contents)
        if isShowing { show(contents) }
    }

    private func show(_ contents: LedgerContents) {
        entries = contents.entries.sorted { $0.occurredDate > $1.occurredDate }
        ownAccounts = contents.ownAccounts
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

import Foundation

/// Merges one record that changed on the relay with this device's copy, against the body both last
/// agreed on. nil stands for a missing or deleted record on any side.
enum SyncMerge {
    struct Sides: Equatable {
        let base: SyncRecord?
        let local: SyncRecord?
        let remote: SyncRecord?
    }

    static func merged(_ sides: Sides) -> SyncRecord? {
        if sides.local == sides.base { return sides.remote }
        if sides.remote == sides.base { return sides.local }
        // A deletion on one side loses to a change on the other.
        guard let local = sides.local else { return sides.remote }
        guard let remote = sides.remote else { return local }
        switch (local, remote) {
        case (.entry(let mine), .entry(let theirs)):
            return .entry(mergedEntry(base: sides.base, local: mine, remote: theirs))
        case (.accounts(let mine), .accounts(let theirs)):
            return .accounts(mergedSet(base: accounts(in: sides.base), local: mine, remote: theirs))
        case (.categories(let mine), .categories(let theirs)):
            return .categories(mergedSet(base: categories(in: sides.base), local: mine, remote: theirs))
        default:
            return remote
        }
    }

    /// Each top-level field takes the side that changed it; when both did, the remote side wins.
    /// Without a base (both devices stored the same receipt) a field counts as changed once it is set.
    static func mergedEntry(base: SyncRecord?, local: LedgerEntry, remote: LedgerEntry) -> LedgerEntry {
        let origin = baseEntry(base) ?? LedgerEntry(id: remote.id, receipt: remote.receipt)
        let sides = EntrySides(base: origin, local: local, remote: remote)
        return LedgerEntry(
            id: remote.id,
            receipt: sides.pick(\.receipt),
            transaction: sides.pick(\.transaction),
            marking: sides.pick(\.marking),
            ownBank: sides.pick(\.ownBank),
            category: sides.pick(\.category),
            assistantFoundNothing: sides.pick(\.assistantFoundNothing)
        )
    }

    /// Local order, then what the remote side added, without what either side removed since the base.
    static func mergedSet<Element: Hashable>(base: [Element], local: [Element], remote: [Element]) -> [Element] {
        let removed = Set(base).subtracting(local).union(Set(base).subtracting(remote))
        var seen = Set<Element>()
        return (local + remote).filter { !removed.contains($0) && seen.insert($0).inserted }
    }

    private static func baseEntry(_ base: SyncRecord?) -> LedgerEntry? {
        guard case .entry(let entry)? = base else { return nil }
        return entry
    }

    private static func accounts(in base: SyncRecord?) -> [OwnAccount] {
        guard case .accounts(let accounts)? = base else { return [] }
        return accounts
    }

    /// No categories record means the starting list.
    private static func categories(in base: SyncRecord?) -> [String] {
        guard case .categories(let names)? = base else { return SpendingCategory.defaults }
        return names
    }

    private struct EntrySides {
        let base: LedgerEntry
        let local: LedgerEntry
        let remote: LedgerEntry

        func pick<Value: Equatable>(_ field: KeyPath<LedgerEntry, Value>) -> Value {
            let localChanged = local[keyPath: field] != base[keyPath: field]
            let remoteChanged = remote[keyPath: field] != base[keyPath: field]
            return localChanged && !remoteChanged ? local[keyPath: field] : remote[keyPath: field]
        }
    }
}

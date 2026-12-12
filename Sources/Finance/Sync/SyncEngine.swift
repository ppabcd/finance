import Foundation

/// The ledger as sync sees it: read what is stored, and store what a merge produced without
/// counting that as a local change (which would push it straight back).
@MainActor
protocol SyncedLedger: AnyObject {
    func storedContents() throws -> LedgerContents
    func applySynced(_ contents: LedgerContents) throws
}

/// What one engine works with: the relay's record store, the record cipher, and the local state.
struct SyncSetup {
    let transport: SyncTransport
    let cipher: SyncCipher
    let stateStore: SyncStateStore
}

/// One sync run: pull everything since the last pull and merge it into the ledger, then push what
/// changed locally since the last agreement. Conflicting pushes are merged like pulls and pushed
/// again, up to three rounds. Every step reads the ledger fresh after a network wait, so saves made
/// meanwhile are merged rather than overwritten.
@MainActor
final class SyncEngine {
    static let maximumRounds = 3
    static let maximumChangesPerPush = 100
    static let maximumPushCharacters = 6 * 1024 * 1024
    static let maximumValueCharacters = 1024 * 1024

    private let ledger: SyncedLedger
    private let setup: SyncSetup

    init(ledger: SyncedLedger, setup: SyncSetup) {
        self.ledger = ledger
        self.setup = setup
    }

    func sync() async throws {
        var state = try setup.stateStore.loadState()
        try await pull(into: &state)
        for _ in 0..<Self.maximumRounds {
            let pending = try localChanges(against: state)
            guard !pending.isEmpty else { return }
            let conflicts = try await push(pending, into: &state)
            guard !conflicts.isEmpty else { return }
            try absorb(conflicts, into: &state)
        }
        throw SyncError.stillConflicting
    }

    // MARK: Pull

    private func pull(into state: inout SyncState) async throws {
        var pulled: [SyncPage.Record] = []
        var since = state.latest
        var page = try await setup.transport.records(since: since)
        pulled += page.records
        while page.more, let last = page.records.last {
            since = last.seq
            page = try await setup.transport.records(since: since)
            pulled += page.records
        }
        try absorb(pulled, into: &state)
        state.latest = max(state.latest, page.latest)
        try setup.stateStore.saveState(state)
    }

    /// Merges records from the relay into the ledger, and remembers them as the new common base.
    private func absorb(_ records: [SyncPage.Record], into state: inout SyncState) throws {
        let stored = try ledger.storedContents()
        var contents = stored
        let names = nameIndex(state: state, contents: stored)
        for record in newestByID(records) {
            guard let remote = opened(record), let name = remote.record?.name ?? names[record.id] else { continue }
            if let known = state.records[name], known.seq >= record.seq { continue }
            let sides = SyncMerge.Sides(base: state.records[name]?.body, local: contents.syncRecord(named: name), remote: remote.record)
            contents.setSyncRecord(SyncMerge.merged(sides), named: name)
            state.records[name] = SyncedRecord(id: record.id, seq: record.seq, body: remote.record)
        }
        if contents != stored {
            contents.entries = contents.entries.map { $0.applying(contents.ownAccounts) }
            try ledger.applySynced(contents)
        }
        try setup.stateStore.saveState(state)
    }

    /// A record from the relay, opened; `record` is nil for a deletion.
    private struct RemoteRecord {
        let record: SyncRecord?
    }

    /// Nil when the record can't be opened, which skips it rather than stopping sync for good.
    private func opened(_ record: SyncPage.Record) -> RemoteRecord? {
        guard let value = record.value else { return RemoteRecord(record: nil) }
        do {
            return RemoteRecord(record: try setup.cipher.open(value, id: record.id))
        } catch {
            NSLog("Skipped a synced record: \(error.localizedDescription)")
            return nil
        }
    }

    /// A deletion carries no name, so it is matched by id against known and local records.
    private func nameIndex(state: SyncState, contents: LedgerContents) -> [String: String] {
        var names: [String: String] = [:]
        for (name, synced) in state.records { names[synced.id] = name }
        for name in contents.syncRecords.keys { names[setup.cipher.recordID(forName: name)] = name }
        return names
    }

    private func newestByID(_ records: [SyncPage.Record]) -> [SyncPage.Record] {
        var newest: [String: SyncPage.Record] = [:]
        for record in records where (newest[record.id]?.seq ?? -1) < record.seq { newest[record.id] = record }
        return newest.values.sorted { $0.seq < $1.seq }
    }

    // MARK: Push

    private struct PendingChange {
        let name: String
        let record: SyncRecord?
        let change: SyncChange
    }

    /// New and changed records against their synced bodies, and deletions of synced records.
    private func localChanges(against state: SyncState) throws -> [PendingChange] {
        let local = try ledger.storedContents().syncRecords
        var pending: [PendingChange] = []
        for (name, record) in local.sorted(by: { $0.key < $1.key }) where state.records[name]?.body != record {
            let sealed = try setup.cipher.seal(record)
            guard sealed.value.count <= Self.maximumValueCharacters else {
                NSLog("A ledger record is too large to sync: \(sealed.value.count) characters")
                continue
            }
            let change = SyncChange(id: sealed.id, base: state.records[name]?.seq ?? 0, value: sealed.value)
            pending.append(PendingChange(name: name, record: record, change: change))
        }
        for (name, synced) in state.records.sorted(by: { $0.key < $1.key }) where synced.body != nil && local[name] == nil {
            pending.append(PendingChange(name: name, record: nil, change: SyncChange(id: synced.id, base: synced.seq, value: nil)))
        }
        return pending
    }

    /// Pushes in batches the relay accepts; returns the conflicts of all batches.
    private func push(_ pending: [PendingChange], into state: inout SyncState) async throws -> [SyncPage.Record] {
        var conflicts: [SyncPage.Record] = []
        for batch in Self.batches(of: pending) {
            let outcome = try await setup.transport.push(batch.map(\.change))
            Self.remember(outcome.applied, of: batch, in: &state)
            try setup.stateStore.saveState(state)
            conflicts += outcome.conflicts
        }
        return conflicts
    }

    /// What the relay applied becomes the new common base.
    private static func remember(_ applied: [SyncPushOutcome.Applied], of batch: [PendingChange], in state: inout SyncState) {
        let byID = Dictionary(batch.map { ($0.change.id, $0) }, uniquingKeysWith: { first, _ in first })
        for change in applied {
            guard let sent = byID[change.id] else { continue }
            state.records[sent.name] = SyncedRecord(id: change.id, seq: change.seq, body: sent.record)
        }
    }

    private static func batches(of pending: [PendingChange]) -> [[PendingChange]] {
        var batches: [[PendingChange]] = [[]]
        var characters = 0
        for item in pending {
            let size = item.change.value?.count ?? 0
            if batches[batches.count - 1].count == maximumChangesPerPush || characters + size > maximumPushCharacters {
                batches.append([])
                characters = 0
            }
            batches[batches.count - 1].append(item)
            characters += size
        }
        return batches.filter { !$0.isEmpty }
    }
}

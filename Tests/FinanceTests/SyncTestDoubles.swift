import CryptoKit
import Foundation
@testable import Finance

/// The relay's sync record store in memory, with the Worker's rules: a global seq, pages, and a
/// change applied only when its base is the record's current seq.
final class FakeSyncRelay: SyncTransport {
    private(set) var stored: [String: SyncPage.Record] = [:]
    private(set) var latest = 0
    private(set) var pushCount = 0
    var pageLimit = 200
    /// Runs once before the next push is applied, e.g. to let another device write first.
    var beforeNextPush: (() -> Void)?

    func records(since seq: Int) async throws -> SyncPage {
        let newer = stored.values.filter { $0.seq > seq }.sorted { $0.seq < $1.seq }
        return SyncPage(records: Array(newer.prefix(pageLimit)), latest: latest, more: newer.count > pageLimit)
    }

    func push(_ changes: [SyncChange]) async throws -> SyncPushOutcome {
        pushCount += 1
        beforeNextPush?()
        beforeNextPush = nil
        var applied: [SyncPushOutcome.Applied] = []
        var conflicts: [SyncPage.Record] = []
        for change in changes {
            guard let current = stored[change.id], current.seq != change.base else {
                applied.append(SyncPushOutcome.Applied(id: change.id, seq: write(change.value, id: change.id)))
                continue
            }
            conflicts.append(current)
        }
        return SyncPushOutcome(applied: applied, conflicts: conflicts)
    }

    /// Writes a record directly, like another device's push would.
    @discardableResult
    func write(_ value: String?, id: String) -> Int {
        latest += 1
        stored[id] = SyncPage.Record(id: id, seq: latest, value: value)
        return latest
    }
}

/// The ledger file in memory.
final class MemoryTransactionVault: TransactionVault {
    private var contents = LedgerContents()

    func loadContents() throws -> LedgerContents { contents }
    func saveContents(_ contents: LedgerContents) throws { self.contents = contents }
}

final class MemorySyncStateStore: SyncStateStore {
    private(set) var state = SyncState()

    func loadState() throws -> SyncState { state }
    func saveState(_ state: SyncState) throws { self.state = state }
    func deleteState() throws { state = SyncState() }
}

final class MemorySyncKeyStore: SyncKeyStore {
    private var key: SymmetricKey?

    func existingKey() throws -> SymmetricKey? { key }
    func save(_ key: SymmetricKey) throws { self.key = key }
}

/// One of the owner's devices: its own ledger and sync state, the shared relay and sync key.
@MainActor
struct SyncedDevice {
    let ledger: TransactionLedger
    let engine: SyncEngine
    let cipher: SyncCipher

    init(relay: FakeSyncRelay, syncKey: SymmetricKey) {
        ledger = TransactionLedger(vault: MemoryTransactionVault(), makeReader: { TransactionReader(extractors: []) })
        cipher = SyncCipher(syncKey: syncKey)
        engine = SyncEngine(ledger: ledger, setup: SyncSetup(transport: relay, cipher: cipher, stateStore: MemorySyncStateStore()))
    }

    var contents: LedgerContents {
        get throws { try ledger.storedContents() }
    }

    func record(_ deliveryID: String) throws {
        try ledger.record(SyncSamples.receipt(deliveryID), deliveryID: deliveryID)
    }
}

enum SyncSamples {
    static func receipt(_ subject: String) -> SealedReceipt {
        SealedReceipt(from: "bank@example.com", domain: "example.com", subject: subject, date: "Mon, 1 Dec 2026 10:00:00 +0700")
    }

    static func entry(_ id: String, category: String? = nil) -> LedgerEntry {
        LedgerEntry(id: id, receipt: receipt(id), category: category)
    }
}

extension OwnAccount {
    /// An account by name only; the app makes them from entries.
    static func named(_ name: String) -> OwnAccount {
        try! JSONDecoder().decode(OwnAccount.self, from: Data(#"{"name":"\#(name)"}"#.utf8))
    }
}

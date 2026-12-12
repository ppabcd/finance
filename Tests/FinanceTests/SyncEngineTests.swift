import CryptoKit
import XCTest
@testable import Finance

@MainActor
final class SyncEngineTests: XCTestCase {
    private let relay = FakeSyncRelay()
    private let syncKey = SymmetricKey(size: .bits256)
    private lazy var mac = SyncedDevice(relay: relay, syncKey: syncKey)
    private lazy var phone = SyncedDevice(relay: relay, syncKey: syncKey)

    func testTwoDevicesConvergeOnEveryKindOfRecord() async throws {
        relay.pageLimit = 2
        for id in ["d1", "d2", "d3"] { try mac.record(id) }
        try mac.ledger.editCategories { try $0.addCategory("Pets") }
        try await mac.engine.sync()
        XCTAssertEqual(relay.stored.count, 4, "every entry and the categories, pushed with base 0")

        try await phone.engine.sync()
        XCTAssertEqual(try phone.contents, try mac.contents)

        try phone.ledger.setCategory("Pets", forEntryID: "d1")
        try mac.ledger.delete(try XCTUnwrap(mac.contents.entries.first { $0.id == "d2" }))
        try await phone.engine.sync()
        try await mac.engine.sync()
        try await phone.engine.sync()

        XCTAssertEqual(try mac.contents.entries.map(\.id).sorted(), ["d1", "d3"])
        XCTAssertEqual(try mac.contents.entries.first { $0.id == "d1" }?.category, "Pets")
        XCTAssertEqual(try phone.contents, try mac.contents)
        XCTAssertTrue(relay.stored.values.contains { $0.value == nil }, "the deletion stays as a tombstone")
    }

    func testAConflictingPushIsMergedAndRetried() async throws {
        try mac.record("d1")
        try await mac.engine.sync()
        try await phone.engine.sync()

        try phone.ledger.setCategory("Transport", forEntryID: "d1")
        let id = mac.cipher.recordID(forName: "entry:d1")
        let concurrent = try mac.cipher.seal(.entry(changed(SyncSamples.entry("d1")) { $0.assistantFoundNothing = true }))
        relay.beforeNextPush = { [relay] in relay.write(concurrent.value, id: id) }
        let pushesBefore = relay.pushCount
        try await phone.engine.sync()

        XCTAssertEqual(relay.pushCount - pushesBefore, 2, "one conflict, then the merged record")
        let stored = try mac.cipher.open(try XCTUnwrap(relay.stored[id]?.value), id: id)
        let expected = changed(SyncSamples.entry("d1")) { $0.category = "Transport"; $0.assistantFoundNothing = true }
        XCTAssertEqual(stored, .entry(expected))
        XCTAssertEqual(try phone.contents.entries, [expected])
    }

    func testAnEntryChangedWhileDeletedElsewhereComesBack() async throws {
        try mac.record("d1")
        try await mac.engine.sync()
        try await phone.engine.sync()

        try mac.ledger.delete(try XCTUnwrap(mac.contents.entries.first))
        try await mac.engine.sync()
        try phone.ledger.setCategory("Food & Drink", forEntryID: "d1")
        try await phone.engine.sync()
        try await mac.engine.sync()

        XCTAssertEqual(try mac.contents.entries.map(\.category), ["Food & Drink"])
        XCTAssertEqual(try phone.contents, try mac.contents)
    }

    func testADeletionReachesTheOtherDevice() async throws {
        try mac.record("d1")
        try mac.record("d2")
        try await mac.engine.sync()
        try await phone.engine.sync()

        try phone.ledger.delete(try XCTUnwrap(phone.contents.entries.first { $0.id == "d1" }))
        try await phone.engine.sync()
        try await mac.engine.sync()

        XCTAssertEqual(try mac.contents.entries.map(\.id), ["d2"])
    }

    func testAReceiptRecordedOnBothDevicesEndsAsOneEntry() async throws {
        try mac.record("d1")
        try mac.ledger.setCategory("Food & Drink", forEntryID: "d1")
        try phone.record("d1")
        try phone.ledger.noteAssistantFoundNothing(forEntryID: "d1")

        try await mac.engine.sync()
        try await phone.engine.sync()
        try await mac.engine.sync()

        let expected = changed(SyncSamples.entry("d1")) { $0.category = "Food & Drink"; $0.assistantFoundNothing = true }
        XCTAssertEqual(try mac.contents.entries, [expected])
        XCTAssertEqual(try phone.contents.entries, [expected])
        XCTAssertEqual(relay.stored.count, 1)
    }

    func testOwnAccountsAndCategoriesMergeAcrossDevices() async throws {
        try mac.ledger.editCategories { $0.removeCategory("Travel") }
        try await mac.engine.sync()
        try phone.ledger.editCategories { try $0.addCategory("Pets") }
        try await phone.engine.sync()
        try await mac.engine.sync()

        let expected = SpendingCategory.defaults.filter { $0 != "Travel" } + ["Pets"]
        XCTAssertEqual(try phone.contents.customCategories, expected)
        XCTAssertEqual(try mac.contents.customCategories, expected)
    }

    func testSyncDoesNotReportItsOwnChangesAsLocalSaves() async throws {
        var saves = 0
        phone.ledger.onSaved = { saves += 1 }
        try mac.record("d1")
        try await mac.engine.sync()
        try await phone.engine.sync()
        XCTAssertEqual(try phone.contents.entries.count, 1)
        XCTAssertEqual(saves, 0)
        try phone.ledger.setCategory("Food & Drink", forEntryID: "d1")
        XCTAssertEqual(saves, 1)
    }

    func testLedgerSyncTurnsOnAndPushesTheWholeLedger() async throws {
        let ledger = TransactionLedger(vault: MemoryTransactionVault(), makeReader: { TransactionReader(extractors: []) })
        try ledger.record(SyncSamples.receipt("d1"), deliveryID: "d1")
        var stores = LedgerSync.Stores()
        let config = RelayConfig(workerURL: URL(string: "https://relay.example")!, deviceToken: "t", privateKeyRaw: Data(), relayAddress: "a@b.c")
        stores.relayConfig = { config }
        stores.keys = MemorySyncKeyStore()
        stores.state = MemorySyncStateStore()
        stores.makeTransport = { [relay] _ in relay }
        let sync = LedgerSync(ledger: ledger, stores: stores)
        await sync.turnOn()

        XCTAssertTrue(sync.isOn)
        XCTAssertEqual(relay.stored.count, 1)
        XCTAssertNotNil(try stores.keys.existingKey())
    }

    private func changed(_ entry: LedgerEntry, _ change: (inout LedgerEntry) -> Void) -> LedgerEntry {
        var updated = entry
        change(&updated)
        return updated
    }
}

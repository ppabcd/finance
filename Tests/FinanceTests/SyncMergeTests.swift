import XCTest
@testable import Finance

final class SyncMergeTests: XCTestCase {
    private let base = SyncSamples.entry("d1")

    func testAnUnchangedLocalRecordTakesTheRemoteOne() {
        let remote = changed(base) { $0.category = "Food" }
        XCTAssertEqual(merged(base: .entry(base), local: .entry(base), remote: .entry(remote)), .entry(remote))
        XCTAssertNil(merged(base: .entry(base), local: .entry(base), remote: nil), "a deletion elsewhere deletes it here")
    }

    func testEntriesMergeFieldByField() {
        let local = changed(base) { $0.category = "Food" }
        let remote = changed(base) { $0.marking = .marked }
        let result = merged(base: .entry(base), local: .entry(local), remote: .entry(remote))
        XCTAssertEqual(result, .entry(changed(base) { $0.category = "Food"; $0.marking = .marked }))
    }

    func testTheRemoteSideWinsAFieldBothChanged() {
        let local = changed(base) { $0.category = "Food"; $0.ownBank = "BCA" }
        let remote = changed(base) { $0.category = "Transport" }
        let result = merged(base: .entry(base), local: .entry(local), remote: .entry(remote))
        XCTAssertEqual(result, .entry(changed(base) { $0.category = "Transport"; $0.ownBank = "BCA" }))
    }

    func testALocallyChangedEntrySurvivesARemoteDeletion() {
        let local = changed(base) { $0.category = "Food" }
        XCTAssertEqual(merged(base: .entry(base), local: .entry(local), remote: nil), .entry(local))
    }

    func testARemoteChangeBringsBackALocallyDeletedEntry() {
        let remote = changed(base) { $0.category = "Food" }
        XCTAssertEqual(merged(base: .entry(base), local: nil, remote: .entry(remote)), .entry(remote))
    }

    func testTheSameReceiptStoredOnTwoDevicesKeepsWhatEitherSet() {
        let local = changed(base) { $0.category = "Food" }
        let remote = changed(base) { $0.assistantFoundNothing = true }
        let result = merged(base: nil, local: .entry(local), remote: .entry(remote))
        XCTAssertEqual(result, .entry(changed(base) { $0.category = "Food"; $0.assistantFoundNothing = true }))
    }

    func testAccountsMergeAsSets() {
        let kept = OwnAccount.named("A"), removed = OwnAccount.named("B")
        let mine = OwnAccount.named("C"), theirs = OwnAccount.named("D")
        let result = merged(base: .accounts([kept, removed]), local: .accounts([kept, mine]), remote: .accounts([kept, removed, theirs]))
        XCTAssertEqual(result, .accounts([kept, mine, theirs]))
    }

    func testCategoriesKeepTheLocalOrderAndBothSidesChanges() {
        let result = merged(
            base: .categories(["Food", "Rent", "Fun"]),
            local: .categories(["Rent", "Food", "Fun", "Pets"]),
            remote: .categories(["Food", "Rent", "Kids"])
        )
        XCTAssertEqual(result, .categories(["Rent", "Food", "Pets", "Kids"]))
    }

    func testCategoriesWithoutABaseStartFromTheDefaults() {
        let local = SpendingCategory.defaults.filter { $0 != "Travel" }
        let result = merged(base: nil, local: .categories(local), remote: .categories(SpendingCategory.defaults + ["Pets"]))
        XCTAssertEqual(result, .categories(local + ["Pets"]))
    }

    private func merged(base: SyncRecord?, local: SyncRecord?, remote: SyncRecord?) -> SyncRecord? {
        SyncMerge.merged(SyncMerge.Sides(base: base, local: local, remote: remote))
    }

    private func changed(_ entry: LedgerEntry, _ change: (inout LedgerEntry) -> Void) -> LedgerEntry {
        var updated = entry
        change(&updated)
        return updated
    }
}

import XCTest
@testable import Finance

@MainActor
final class AppLockTests: XCTestCase {
    func testLockIsOnUnlessTheStoredChoiceSaysOff() {
        XCTAssertTrue(AppLock(authenticator: DeviceOwnerAuthenticator(), requirement: StoredChoice(isRequired: true)).isLocked)
        XCTAssertFalse(AppLock(authenticator: DeviceOwnerAuthenticator(), requirement: StoredChoice(isRequired: false)).isLocked)
    }

    func testTurningTheLockOnIsStored() {
        let choice = StoredChoice(isRequired: false)
        let lock = AppLock(authenticator: DeviceOwnerAuthenticator(), requirement: choice)
        lock.requireAuthentication()
        XCTAssertTrue(choice.isRequired)
        XCTAssertTrue(lock.isLocked)
    }

    func testPreferencesNoLongerTurnTheLockOff() {
        UserDefaults.standard.set(false, forKey: "requiresDeviceOwnerAuthentication")
        defer { UserDefaults.standard.removeObject(forKey: "requiresDeviceOwnerAuthentication") }
        XCTAssertTrue(AppLock(authenticator: DeviceOwnerAuthenticator(), requirement: StoredChoice(isRequired: true)).isLocked)
    }
}

private final class StoredChoice: LockRequirementStore {
    var isRequired: Bool

    init(isRequired: Bool) {
        self.isRequired = isRequired
    }

    func isLockRequired() -> Bool { isRequired }
    func setLockRequired(_ isRequired: Bool) throws { self.isRequired = isRequired }
}

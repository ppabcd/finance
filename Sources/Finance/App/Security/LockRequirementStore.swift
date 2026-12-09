import Foundation

/// Where the "Touch ID lock is off" choice lives. Not in preferences: any same-user process
/// can write those with `defaults`. Anything missing or unreadable means the lock stays on.
protocol LockRequirementStore {
    func isLockRequired() -> Bool
    func setLockRequired(_ isRequired: Bool) throws
}

struct KeychainLockRequirementStore: LockRequirementStore {
    private static let lockOffMarker = Data("lock-off".utf8)
    private let item = KeychainItem(service: "id.rezajuliandri.finance.applock", account: "requirement")

    func isLockRequired() -> Bool {
        (try? item.load()) != Self.lockOffMarker
    }

    func setLockRequired(_ isRequired: Bool) throws {
        if isRequired { return try item.delete() }
        try item.save(Self.lockOffMarker)
    }
}

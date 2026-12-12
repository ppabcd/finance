#if os(macOS)
import AppKit
#else
import Combine
import Foundation
#endif

/// Gates the ledger behind device-owner authentication, and locks again after idle time,
/// sleep, screen lock or a user switch.
@MainActor
final class AppLock: ObservableObject {
    private static let idleTimeout: TimeInterval = 5 * 60
    private static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")
    private static let screensaverStartedNotification = Notification.Name("com.apple.screensaver.didstart")

    @Published private(set) var isLocked: Bool
    @Published private(set) var requiresAuthentication: Bool
    @Published private(set) var failureMessage: String?

    private let authenticator: DeviceOwnerAuthenticator
    private let requirement: LockRequirementStore
    private var lastActivity = Date.distantPast
    /// Kept for the app's lifetime; the lock is never torn down before the process exits.
    private var lockTriggerObservers: [NSObjectProtocol] = []
    /// Counts lock events, so an unlock approved while the Mac went to sleep doesn't undo that lock.
    private var lockCount = 0
    /// One prompt at a time: requests that arrive meanwhile wait for its outcome.
    private var pendingUnlock: Task<Void, Never>?

    init(authenticator: DeviceOwnerAuthenticator, requirement: LockRequirementStore = KeychainLockRequirementStore()) {
        let requiresAuthentication = requirement.isLockRequired()
        self.authenticator = authenticator
        self.requirement = requirement
        self.requiresAuthentication = requiresAuthentication
        self.isLocked = requiresAuthentication
        observeLockTriggers()
    }

    func relockIfIdle() {
        guard !isLocked else { return }
        if Date().timeIntervalSince(lastActivity) > Self.idleTimeout { return lock() }
        lastActivity = Date()
    }

    /// Like relockIfIdle, but for checks the owner didn't trigger (an incoming notification), so it
    /// doesn't count as activity and can't keep the app unlocked.
    func lockIfIdle() {
        guard !isLocked, Date().timeIntervalSince(lastActivity) > Self.idleTimeout else { return }
        lock()
    }

    func lock() {
        lockCount += 1
        isLocked = requiresAuthentication
    }

    func unlock(reason: String = "show your Finance ledger") async {
        guard isLocked else { return }
        if let pendingUnlock { return await pendingUnlock.value }
        let lockCountBefore = lockCount
        let attempt = Task { @MainActor in
            guard await confirmOwner(reason: reason), lockCount == lockCountBefore else { return }
            isLocked = false
            lastActivity = Date()
        }
        pendingUnlock = attempt
        await attempt.value
        pendingUnlock = nil
    }

    func requireAuthentication() {
        do {
            try requirement.setLockRequired(true)
            failureMessage = nil
        } catch {
            failureMessage = error.localizedDescription
        }
        // Locks for this session even if storing failed; a missing choice reads as "on" next launch anyway.
        requiresAuthentication = true
        lock()
    }

    /// Turning the lock off needs the owner too, or anyone at an unlocked Mac could do it.
    func stopRequiringAuthentication() async {
        guard await confirmOwner(reason: "turn off the Touch ID lock") else { return }
        do {
            try requirement.setLockRequired(false)
        } catch {
            failureMessage = error.localizedDescription
            return
        }
        requiresAuthentication = false
        isLocked = false
    }

    func confirmOwner(reason: String) async -> Bool {
        do {
            try await authenticator.authenticate(reason: reason)
            failureMessage = nil
            return true
        } catch {
            failureMessage = authenticator.userFacingMessage(for: error)
            return false
        }
    }

    /// On iOS the app locks when its scene leaves the foreground instead.
    private func observeLockTriggers() {
        #if os(macOS)
        let workspace = NSWorkspace.shared.notificationCenter
        let triggers: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), Self.screenLockedNotification),
            (DistributedNotificationCenter.default(), Self.screensaverStartedNotification),
        ]
        lockTriggerObservers = triggers.map { center, name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            }
        }
        #endif
    }
}

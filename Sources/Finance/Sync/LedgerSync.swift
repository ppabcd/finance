import CryptoKit
import Foundation

/// Keeps this device's ledger in step with the owner's other devices. Sync is on once this device
/// has both a relay config and the sync key. Runs are coalesced (a request during a run starts one
/// more run after it), and a local save starts one after a short pause, so a burst of edits is
/// pushed once.
@MainActor
final class LedgerSync: ObservableObject {
    enum Status: Equatable {
        case idle
        case syncing
        case synced(Date)
        case failed(String)
    }

    /// Where sync keeps what it needs, and how it reaches the relay (tests swap these).
    struct Stores {
        var relayConfig: () throws -> RelayConfig? = { try RelayConfigVault().load() }
        var keys: SyncKeyStore = KeychainSyncKeyStore()
        var state: SyncStateStore = EncryptedFileSyncStateStore(file: EncryptedFileSyncStateStore.standardFile)
        var makeTransport: (RelayConfig) -> SyncTransport = { SyncAPI(config: $0) }
    }

    static let saveDelay: Duration = .seconds(2)

    @Published private(set) var isOn = false
    @Published private(set) var status = Status.idle

    private let ledger: SyncedLedger
    private let stores: Stores
    private var running: Task<Void, Never>?
    private var wantsAnotherRun = false
    private var pendingSave: Task<Void, Never>?
    /// Kept for the app's lifetime, like the sync itself.
    private var periodicTimer: Timer?

    init(ledger: SyncedLedger, stores: Stores = Stores()) {
        self.ledger = ledger
        self.stores = stores
    }

    /// At launch or when the app comes to the foreground: syncs if sync is on.
    func start() {
        isOn = (try? currentEngine()) != nil
        if isOn { requestSync() }
    }

    /// Turns sync on with a new sync key (the first device), or the one already stored, and pushes
    /// the whole ledger. The local state starts over, so every record goes up with base 0.
    func turnOn() async {
        do {
            guard try stores.relayConfig() != nil else { throw RelayError.notConfigured }
            if try stores.keys.existingKey() == nil { try stores.keys.save(SymmetricKey(size: .bits256)) }
            try stores.state.deleteState()
            isOn = true
        } catch {
            return status = .failed(error.localizedDescription)
        }
        await syncNow()
    }

    /// The stored sync key, to put into a pairing code.
    func syncKey() throws -> SymmetricKey {
        guard let key = try stores.keys.existingKey() else { throw SyncError.notTurnedOn }
        return key
    }

    func requestSync() {
        guard running == nil else { return wantsAnotherRun = true }
        running = Task { await syncUntilSettled() }
    }

    /// Requests a run and waits until it (and any run requested meanwhile) is done.
    func syncNow() async {
        requestSync()
        await running?.value
    }

    /// Wired to `TransactionLedger.onSaved`.
    func ledgerDidSave() {
        guard isOn else { return }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.saveDelay)) != nil else { return }
            self?.requestSync()
        }
    }

    /// Syncs every `interval` while the app runs, e.g. every five minutes on the Mac.
    func syncPeriodically(every interval: TimeInterval) {
        periodicTimer?.invalidate()
        periodicTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.start() }
        }
    }

    private func syncUntilSettled() async {
        repeat {
            wantsAnotherRun = false
            await syncOnce()
        } while wantsAnotherRun
        running = nil
    }

    private func syncOnce() async {
        do {
            guard let engine = try currentEngine() else { return isOn = false }
            status = .syncing
            try await engine.sync()
            status = .synced(Date())
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// Built fresh for every run, so a changed relay config or a revoked token takes effect.
    private func currentEngine() throws -> SyncEngine? {
        guard let config = try stores.relayConfig(), let key = try stores.keys.existingKey() else { return nil }
        let setup = SyncSetup(transport: stores.makeTransport(config), cipher: SyncCipher(syncKey: key), stateStore: stores.state)
        return SyncEngine(ledger: ledger, setup: setup)
    }
}

import Foundation

/// The sync engine's way in (Sources/Finance/Sync). The relay client tells it when the relay has
/// been caught up with on activation, and when another device announced new sync records.
@MainActor
protocol IOSRelaySyncHook: AnyObject {
    func relayDidCatchUp(using config: RelayConfig) async
    func relayAnnouncedSync(latest: Int, using config: RelayConfig) async
}

/// Takes bank receipts off the owner's relay while the app is in the foreground: on activation it
/// lists the pending ones (GET /v1/transactions) and hands each to TransactionInbox, which records
/// it and only then acknowledges it. While active it also holds the relay's WebSocket open.
@MainActor
final class IOSRelayClient: ObservableObject {
    enum Status: Equatable {
        case notPaired
        case checking
        case connected
        case idle
        case offline(String)
    }

    @Published private(set) var status = Status.notPaired
    @Published private(set) var relayAddress: String?
    @Published private(set) var lastCaughtUp: Date?

    weak var syncHook: IOSRelaySyncHook?

    private let vault: RelayConfigVault
    private let inbox: TransactionInbox
    private var stream: IOSRelayStream?
    private var isActive = false

    init(vault: RelayConfigVault, inbox: TransactionInbox) {
        self.vault = vault
        self.inbox = inbox
    }

    var isPaired: Bool {
        status != .notPaired
    }

    /// Also used for pull to refresh and after pairing.
    func becomeActive() async {
        isActive = true
        guard let config = loadConfig() else { return }
        status = .checking
        do {
            let pending = try await IOSPendingReceipts(config: config).fetch()
            for delivery in pending { inbox.receive(delivery, relay: config) }
            lastCaughtUp = .now
            status = stream?.isOpen == true ? .connected : .idle
        } catch {
            status = .offline(error.localizedDescription)
        }
        guard isActive else { return }
        openStream(using: config)
        await syncHook?.relayDidCatchUp(using: config)
    }

    func resignActive() {
        isActive = false
        closeStream()
        if isPaired { status = .idle }
    }

    /// After unpairing: the stored config is gone, so is the connection.
    func forgetConnection() {
        closeStream()
        relayAddress = nil
        lastCaughtUp = nil
        status = .notPaired
    }

    func currentConfig() -> RelayConfig? {
        try? vault.load()
    }

    private func loadConfig() -> RelayConfig? {
        do {
            guard let config = try vault.load() else {
                forgetConnection()
                return nil
            }
            relayAddress = config.relayAddress
            return config
        } catch {
            status = .offline(error.localizedDescription)
            return nil
        }
    }

    private func openStream(using config: RelayConfig) {
        guard stream == nil else { return }
        let opened = IOSRelayStream(config: config)
        opened.onDelivery = { [weak self] delivery in self?.inbox.receive(delivery, relay: config) }
        opened.onSyncAnnouncement = { [weak self] latest in self?.announceSync(latest: latest, using: config) }
        opened.onStateChange = { [weak self] state in self?.streamChanged(to: state) }
        stream = opened
        opened.open()
    }

    private func closeStream() {
        stream?.close()
        stream = nil
    }

    private func announceSync(latest: Int, using config: RelayConfig) {
        Task { await syncHook?.relayAnnouncedSync(latest: latest, using: config) }
    }

    private func streamChanged(to state: IOSRelayStream.State) {
        guard isActive, status != .checking else { return }
        switch state {
        case .open: status = .connected
        case .closed(let reason): status = reason.map(Status.offline) ?? .idle
        }
    }
}

/// The relay's catch-up list of sealed receipts not yet acknowledged by any device.
struct IOSPendingReceipts {
    let config: RelayConfig

    func fetch() async throws -> [RelayDelivery] {
        var request = URLRequest(url: config.workerURL.appending(path: "v1/transactions"))
        request.setValue("Bearer \(config.deviceToken)", forHTTPHeaderField: "Authorization")
        let (body, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 200 else { throw RelayHTTPError(statusCode: statusCode) }
        return try JSONDecoder().decode([RelayDelivery].self, from: body)
    }
}

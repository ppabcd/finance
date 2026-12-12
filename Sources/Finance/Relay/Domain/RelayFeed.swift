import AppKit
import CryptoKit

/// Holds a WebSocket open to the owner's relay Worker. Bank receipts go to `onTransactionDelivery`;
/// Gmail's forwarding confirmations are listed for the settings screen. Reconnects with backoff,
/// and right away after the Mac wakes up.
@MainActor
final class RelayFeed: ObservableObject {
    enum ConnectionState: Equatable {
        case notConfigured
        case connecting
        case connected
        case offline(String)
    }

    private struct RelayLink {
        let socket: URLSessionWebSocketTask
        let privateKey: Curve25519.KeyAgreement.PrivateKey
        let config: RelayConfig
    }

    private static let initialReconnectDelay: TimeInterval = 1
    private static let maxReconnectDelay: TimeInterval = 60
    private static let tickInterval: TimeInterval = 25

    @Published private(set) var confirmations: [GmailConfirmation] = []
    @Published private(set) var state = ConnectionState.notConfigured
    @Published private(set) var relayAddress: String?

    /// Bank receipts, recorded by TransactionInbox.
    var onTransactionDelivery: ((RelayDelivery, RelayConfig) -> Void)?
    /// Another device pushed ledger changes (`{"kind":"sync"}`).
    var onSyncRequested: () -> Void = {}

    private let vault: RelayConfigVault
    private let session = URLSession(configuration: .ephemeral)
    private var link: RelayLink?
    private var reconnectDelay = RelayFeed.initialReconnectDelay
    private var reconnectTask: Task<Void, Never>?
    /// Kept for the app's lifetime, like the feed itself.
    private var tickTimer: Timer?
    private var wakeObserver: NSObjectProtocol?

    init(vault: RelayConfigVault) {
        self.vault = vault
        startTicking()
        observeWake()
    }

    func start() {
        do {
            guard let config = try vault.load() else { return state = .notConfigured }
            relayAddress = config.relayAddress
            try connect(using: config)
        } catch {
            state = .offline(error.localizedDescription)
        }
    }

    func adopt(_ config: RelayConfig) throws {
        try vault.save(config)
        disconnect()
        start()
    }

    func forget() throws {
        disconnect()
        try vault.delete()
        confirmations = []
        relayAddress = nil
        state = .notConfigured
    }

    func currentConfig() throws -> RelayConfig? {
        try vault.load()
    }

    /// Keeps an updated config without reconnecting.
    func remember(_ config: RelayConfig) throws {
        try vault.save(config)
    }

    func activeConfirmations(at date: Date) -> [GmailConfirmation] {
        confirmations.filter { $0.isActive(at: date) }
    }

    func dismiss(_ confirmation: GmailConfirmation) {
        confirmations.removeAll { $0.id == confirmation.id }
    }

    // MARK: Connection

    private func connect(using config: RelayConfig) throws {
        let privateKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: config.privateKeyRaw)
        var request = URLRequest(url: config.workerURL.appending(path: "v1/stream"))
        request.setValue("Bearer \(config.deviceToken)", forHTTPHeaderField: "Authorization")
        let socket = session.webSocketTask(with: request)
        link = RelayLink(socket: socket, privateKey: privateKey, config: config)
        state = .connecting
        socket.resume()
        listen(on: socket)
        confirmAlive(socket)
    }

    private func listen(on socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            Task { @MainActor in self?.receive(result, on: socket) }
        }
    }

    private func receive(_ result: Result<URLSessionWebSocketTask.Message, Error>, on socket: URLSessionWebSocketTask) {
        guard link?.socket === socket else { return }
        switch result {
        case .success(let message):
            markConnected()
            accept(message)
            listen(on: socket)
        case .failure(let error):
            connectionLost(error)
        }
    }

    private func confirmAlive(_ socket: URLSessionWebSocketTask) {
        socket.sendPing { [weak self] error in
            Task { @MainActor in self?.pingAnswered(error, on: socket) }
        }
    }

    private func pingAnswered(_ error: Error?, on socket: URLSessionWebSocketTask) {
        guard link?.socket === socket else { return }
        if let error { return connectionLost(error) }
        markConnected()
    }

    private func markConnected() {
        state = .connected
        reconnectDelay = Self.initialReconnectDelay
    }

    private func connectionLost(_ error: Error) {
        state = .offline(error.localizedDescription)
        tearDownLink()
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        let delay = reconnectDelay
        reconnectDelay = min(reconnectDelay * 2, Self.maxReconnectDelay)
        reconnectTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return // cancelled: a newer connection attempt replaced this one
            }
            self?.start()
        }
    }

    private func disconnect() {
        reconnectTask?.cancel()
        tearDownLink()
        reconnectDelay = Self.initialReconnectDelay
    }

    private func tearDownLink() {
        link?.socket.cancel(with: .goingAway, reason: nil)
        link = nil
    }

    // MARK: Deliveries

    private func accept(_ message: URLSessionWebSocketTask.Message) {
        guard case .string(let text) = message, let link else { return }
        let body = Data(text.utf8)
        switch RelayMessageKind(message: body) {
        case .delivery: acceptDelivery(body, from: link)
        case .sync: onSyncRequested()
        case .unknown: return
        }
    }

    private func acceptDelivery(_ body: Data, from link: RelayLink) {
        do {
            let delivery = try JSONDecoder().decode(RelayDelivery.self, from: body)
            switch delivery.kind {
            case .transaction: onTransactionDelivery?(delivery, link.config)
            case .confirmation: add(try GmailConfirmation(delivery: delivery, privateKey: link.privateKey))
            }
        } catch {
            NSLog("Skipped a relay message: \(error.localizedDescription)")
        }
    }

    private func add(_ confirmation: GmailConfirmation) {
        guard !confirmations.contains(where: { $0.id == confirmation.id }) else { return }
        confirmations.insert(confirmation, at: 0)
    }

    // MARK: Housekeeping

    private func startTicking() {
        tickTimer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Pings keep idle connections from being dropped silently; expired confirmations are cleared away.
    private func tick() {
        if let socket = link?.socket { confirmAlive(socket) }
        let now = Date()
        if confirmations.contains(where: { !$0.isActive(at: now) }) {
            confirmations.removeAll { !$0.isActive(at: now) }
        }
    }

    private func observeWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconnectAfterWake() }
        }
    }

    private func reconnectAfterWake() {
        guard state != .notConfigured else { return }
        disconnect()
        start()
    }
}

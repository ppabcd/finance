import Foundation

/// The relay's WebSocket (/v1/stream), held only while the app is active. Bank receipts go to
/// `onDelivery`, `{"kind":"sync"}` notices to `onSyncAnnouncement`; any other kind (Gmail
/// confirmations, kinds added later) is ignored. Reconnects with backoff until closed.
@MainActor
final class IOSRelayStream {
    enum State: Equatable {
        case open
        case closed(String?)
    }

    /// Just enough of a message to route it; deliveries are decoded in full afterwards.
    private struct MessageHeader: Decodable {
        let kind: String
        let latest: Int?
    }

    private static let pingInterval: Duration = .seconds(25)
    private static let maxReconnectDelay: Double = 60

    var onDelivery: (RelayDelivery) -> Void = { _ in }
    var onSyncAnnouncement: (Int) -> Void = { _ in }
    var onStateChange: (State) -> Void = { _ in }
    private(set) var isOpen = false

    private let config: RelayConfig
    private let session = URLSession(configuration: .ephemeral)
    private var connection: Task<Void, Never>?
    /// The current socket, so closing doesn't wait for its next message.
    private var socket: URLSessionWebSocketTask?
    private var reconnectDelay = 1.0

    init(config: RelayConfig) {
        self.config = config
    }

    func open() {
        guard connection == nil else { return }
        connection = Task { [weak self] in await self?.keepConnected() }
    }

    func close() {
        connection?.cancel()
        connection = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        isOpen = false
        // A closed stream reports nothing more, also from a connection that is still winding down.
        onDelivery = { _ in }
        onSyncAnnouncement = { _ in }
        onStateChange = { _ in }
    }

    private func keepConnected() async {
        while !Task.isCancelled {
            let reason = await listenUntilDropped()
            isOpen = false
            onStateChange(.closed(Task.isCancelled ? nil : reason))
            try? await Task.sleep(for: .seconds(reconnectDelay))
            reconnectDelay = min(reconnectDelay * 2, Self.maxReconnectDelay)
        }
    }

    /// One connection, until it fails or the stream is closed. Returns why it ended.
    private func listenUntilDropped() async -> String {
        var request = URLRequest(url: config.workerURL.appending(path: "v1/stream"))
        request.setValue("Bearer \(config.deviceToken)", forHTTPHeaderField: "Authorization")
        let socket = session.webSocketTask(with: request)
        self.socket = socket
        socket.resume()
        let pinging = Task { await keepAlive(socket) }
        defer {
            pinging.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }
        do {
            while !Task.isCancelled {
                let message = try await socket.receive()
                markOpen()
                route(message)
            }
        } catch {
            return error.localizedDescription
        }
        return "Closed"
    }

    private func markOpen() {
        guard !isOpen else { return }
        isOpen = true
        reconnectDelay = 1
        onStateChange(.open)
    }

    private func route(_ message: URLSessionWebSocketTask.Message) {
        guard case .string(let text) = message else { return }
        let body = Data(text.utf8)
        guard let header = try? JSONDecoder().decode(MessageHeader.self, from: body) else { return }
        switch header.kind {
        case "transaction": decodeDelivery(body)
        case "sync": header.latest.map(onSyncAnnouncement)
        default: break // unknown kinds are expected from newer relays
        }
    }

    private func decodeDelivery(_ body: Data) {
        do {
            onDelivery(try JSONDecoder().decode(RelayDelivery.self, from: body))
        } catch {
            NSLog("Skipped a relay message: \(error.localizedDescription)")
        }
    }

    /// Pings keep an idle connection from being dropped silently; the first answer means it is open.
    private func keepAlive(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            if await Self.ping(socket) { markOpen() }
            try? await Task.sleep(for: Self.pingInterval)
        }
    }

    private static func ping(_ socket: URLSessionWebSocketTask) async -> Bool {
        await withCheckedContinuation { answered in
            socket.sendPing { error in answered.resume(returning: error == nil) }
        }
    }
}

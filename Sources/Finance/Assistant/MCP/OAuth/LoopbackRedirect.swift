import Foundation
import Network

/// Catches the browser's return from sign-in on http://127.0.0.1:<port>/callback (RFC 8252 loopback
/// redirect). Listens on the loopback interface only, answers one request, and stops.
final class LoopbackRedirect {
    private static let timeout: TimeInterval = 5 * 60
    private static let page = """
        HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n\
        <html><body style="font-family:-apple-system;padding:40px"><h3>Signed in to Finance.</h3>\
        <p>You can close this tab.</p></body></html>
        """

    private let listener: NWListener
    private let queue = DispatchQueue(label: "finance.oauth-loopback")
    private var waiter: CheckedContinuation<URL, Error>?
    private let lock = NSLock()

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the redirect URI with the port the system chose.
    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<URL, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { [weak self] state in
                guard !resumed, let self else { return }
                switch state {
                case .ready:
                    resumed = true
                    ready.resume(returning: URL(string: "http://127.0.0.1:\(self.listener.port?.rawValue ?? 0)/callback")!)
                case .failed(let error):
                    resumed = true
                    ready.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: queue)
        }
    }

    /// Waits for the browser to come back, at most five minutes.
    func callback() async throws -> URL {
        defer { listener.cancel() }
        return try await withCheckedThrowingContinuation { waiter in
            lock.withLock { self.waiter = waiter }
            queue.asyncAfter(deadline: .now() + Self.timeout) { [weak self] in self?.finish(.failure(OAuthError.timedOut)) }
        }
    }

    func cancel() {
        finish(.failure(OAuthError.denied("cancelled")))
        listener.cancel()
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] content, _, _, _ in
            let request = String(decoding: content ?? Data(), as: UTF8.self)
            connection.send(content: Data(Self.page.utf8), completion: .contentProcessed { _ in connection.cancel() })
            guard let url = Self.callbackURL(in: request) else { return }
            self?.finish(.success(url))
        }
    }

    /// The URL of "GET /callback?code=…&state=… HTTP/1.1"; anything else (a favicon) is ignored.
    static func callbackURL(in request: String) -> URL? {
        let parts = request.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, parts[0] == "GET", parts[1].hasPrefix("/callback") else { return nil }
        return URL(string: "http://127.0.0.1" + parts[1])
    }

    private func finish(_ outcome: Result<URL, Error>) {
        let waiter = lock.withLock {
            defer { self.waiter = nil }
            return self.waiter
        }
        waiter?.resume(with: outcome)
    }
}

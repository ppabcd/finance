import Foundation

struct RelayHTTPError: LocalizedError {
    let statusCode: Int

    var errorDescription: String? {
        statusCode == 401
            ? "The relay didn't accept this Mac's token. Set it up again in Settings."
            : "The relay answered with HTTP \(statusCode)."
    }
}

/// Reads and replaces one of the relay's sender lists with this Mac's device token, so it can be
/// changed any time without a Cloudflare API token: the forwarding accounts (v1/senders) or the
/// banks whose receipts are recorded (v1/transaction-senders).
struct RelaySenders {
    static let transactionSendersPath = "v1/transaction-senders"

    private let config: RelayConfig
    private let path: String
    private let session = URLSession(configuration: .ephemeral)

    init(config: RelayConfig, path: String = "v1/senders") {
        self.config = config
        self.path = path
    }

    func current() async throws -> [String] {
        try await send(request(method: "GET"))
    }

    func replace(with addresses: [String]) async throws -> [String] {
        var putRequest = request(method: "PUT")
        putRequest.httpBody = try JSONEncoder().encode(addresses)
        putRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await send(putRequest)
    }

    private func request(method: String) -> URLRequest {
        var request = URLRequest(url: config.workerURL.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(config.deviceToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> [String] {
        let (body, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 200 else { throw RelayHTTPError(statusCode: statusCode) }
        return try JSONDecoder().decode([String].self, from: body)
    }
}

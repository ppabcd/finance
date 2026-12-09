import Foundation

/// Tells the relay a receipt is safely stored on this Mac, so its sealed copy is deleted now
/// rather than after seven days.
struct RelayTransactions {
    private let config: RelayConfig
    private let session = URLSession(configuration: .ephemeral)

    init(config: RelayConfig) {
        self.config = config
    }

    func acknowledge(deliveryID: String) async throws {
        var request = URLRequest(url: config.workerURL.appending(path: "v1/transactions/\(deliveryID)"))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(config.deviceToken)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 204 else { throw RelayHTTPError(statusCode: statusCode) }
    }
}

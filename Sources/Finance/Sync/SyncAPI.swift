import Foundation

/// The relay's sync and device endpoints, with this device's token.
struct SyncAPI: SyncTransport {
    static let pageLimit = 200

    private let config: RelayConfig
    private let session: URLSession

    init(config: RelayConfig, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.config = config
        self.session = session
    }

    func records(since seq: Int) async throws -> SyncPage {
        var components = URLComponents(url: config.workerURL.appending(path: "v1/sync"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "since", value: String(seq)), URLQueryItem(name: "limit", value: String(Self.pageLimit)),
        ]
        guard let url = components?.url else { throw RelayError.notConfigured }
        return try await send(authorized(URLRequest(url: url)), expecting: 200)
    }

    func push(_ changes: [SyncChange]) async throws -> SyncPushOutcome {
        let request = try jsonRequest(path: "v1/sync", body: ["changes": changes])
        return try await send(request, expecting: 200)
    }

    /// A one-time code for a new device, valid for ten minutes.
    func createPairing() async throws -> PairingCode {
        var request = authorized(URLRequest(url: config.workerURL.appending(path: "v1/pairings")))
        request.httpMethod = "POST"
        return try await send(request, expecting: 201)
    }

    func devices() async throws -> [SyncDevice] {
        try await send(authorized(URLRequest(url: config.workerURL.appending(path: "v1/devices"))), expecting: 200)
    }

    func revokeDevice(id: String) async throws {
        var request = authorized(URLRequest(url: config.workerURL.appending(path: "v1/devices/\(id)")))
        request.httpMethod = "DELETE"
        let (_, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 204 else { throw RelayHTTPError(statusCode: statusCode) }
    }

    private func jsonRequest(path: String, body: some Encodable) throws -> URLRequest {
        var request = authorized(URLRequest(url: config.workerURL.appending(path: path)))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func authorized(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue("Bearer \(config.deviceToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send<Answer: Decodable>(_ request: URLRequest, expecting expectedStatus: Int) async throws -> Answer {
        let (body, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == expectedStatus else { throw RelayHTTPError(statusCode: statusCode) }
        return try JSONDecoder().decode(Answer.self, from: body)
    }
}

/// `POST /v1/pairings`: the code goes into the QR code, never back to the relay but from the new device.
struct PairingCode: Codable, Equatable {
    let code: String
    let expiresAt: Double
}

/// One device that may use the relay, as `GET /v1/devices` lists it. Times are in milliseconds.
struct SyncDevice: Codable, Equatable, Identifiable {
    static let primaryID = "primary"

    let id: String
    let name: String
    let platform: String
    let addedAt: Double?
    let lastSeenAt: Double?
    let current: Bool

    var isPrimary: Bool { id == Self.primaryID }

    var lastSeen: Date? {
        lastSeenAt.map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

/// What a new device sends `POST /v1/devices`, with the pairing code as its only credential.
struct DeviceRegistration: Encodable {
    let pairingCode: String
    let name: String
    let platform: String
    let tokenSha256: String

    /// Registers the device without a bearer token; 403 means the code was unknown, expired or used.
    func register(at workerURL: URL, session: URLSession = URLSession(configuration: .ephemeral)) async throws -> String {
        var request = URLRequest(url: workerURL.appending(path: "v1/devices"))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(self)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (body, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 201: return try JSONDecoder().decode(RegisteredDevice.self, from: body).id
        case 403: throw SyncError.pairingRejected
        case 409: throw SyncError.tooManyDevices
        case let statusCode: throw RelayHTTPError(statusCode: statusCode)
        }
    }

    private struct RegisteredDevice: Decodable {
        let id: String
    }
}

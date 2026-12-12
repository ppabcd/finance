import Foundation

/// One page of `GET /v1/sync`.
struct SyncPage: Codable, Equatable {
    struct Record: Codable, Equatable {
        let id: String
        let seq: Int
        let value: String?
    }

    let records: [Record]
    let latest: Int
    let more: Bool
}

/// One change in `POST /v1/sync`: applied only if the record's seq on the relay is still `base`.
struct SyncChange: Codable, Equatable {
    let id: String
    let base: Int
    let value: String?

    /// Swift drops nil values from JSON; the relay needs `"value": null` for a deletion.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(base, forKey: .base)
        try container.encode(value, forKey: .value)
    }
}

/// The answer to `POST /v1/sync`.
struct SyncPushOutcome: Codable, Equatable {
    struct Applied: Codable, Equatable {
        let id: String
        let seq: Int
    }

    let applied: [Applied]
    let conflicts: [SyncPage.Record]
}

/// The relay's record store, as the sync engine uses it. `SyncAPI` talks to the Worker; tests use
/// an in-memory store with the same rules.
protocol SyncTransport {
    func records(since seq: Int) async throws -> SyncPage
    func push(_ changes: [SyncChange]) async throws -> SyncPushOutcome
}

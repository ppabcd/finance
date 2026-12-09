import Foundation

/// What a Worker deploy carries besides its keys: the seeds of both sender lists.
struct RelayWorkerSettings: Equatable {
    /// The owner's Gmail accounts that forward receipts.
    var allowedSenders: [String]
    /// The banks whose receipts are recorded.
    var transactionSenders: [String]

    /// The relay's current lists, so a redeploy keeps the edits made since the last one.
    static func current(for config: RelayConfig) async throws -> RelayWorkerSettings {
        RelayWorkerSettings(
            allowedSenders: try await RelaySenders(config: config).current(),
            transactionSenders: try await RelaySenders(config: config, path: RelaySenders.transactionSendersPath).current()
        )
    }
}

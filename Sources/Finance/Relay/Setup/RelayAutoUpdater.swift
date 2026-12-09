import Foundation

/// Redeploys the relay Worker when this app carries a newer one, using the kept update token.
/// Without a kept token it only reports that the Worker is outdated ("Update Relay" in Settings).
@MainActor
final class RelayAutoUpdater: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var isWorkerOutdated = RelayWorkerVersion.isUpdateAvailable()
    @Published private(set) var isUpdating = false
    @Published private(set) var problem: String?

    private let token = RelayUpdateToken()
    private let feed: RelayFeed
    private var deployObservation: NSObjectProtocol?

    init(feed: RelayFeed) {
        self.feed = feed
        isEnabled = token.load() != nil
        deployObservation = NotificationCenter.default.addObserver(
            forName: RelayWorkerVersion.deployedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.isWorkerOutdated = RelayWorkerVersion.isUpdateAvailable() }
        }
    }

    /// The token is kept only after it has actually updated the relay, so a token with the wrong
    /// permissions is caught now rather than at the next app update.
    func enable(with apiToken: String) async {
        let trimmed = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, await redeploy(using: trimmed) else { return }
        do {
            try token.keep(trimmed)
            isEnabled = true
        } catch {
            problem = "Couldn't keep the token in the Keychain: \(error.localizedDescription)"
        }
    }

    func disable() {
        token.forget()
        isEnabled = false
        problem = nil
    }

    func updateIfNeeded() async {
        guard isWorkerOutdated, !isUpdating, feed.state != .notConfigured, let kept = token.load() else { return }
        await redeploy(using: kept)
    }

    @discardableResult
    private func redeploy(using apiToken: String) async -> Bool {
        isUpdating = true
        defer { isUpdating = false }
        do {
            guard let config = try feed.currentConfig() else { throw RelaySetupError.relayNotSetUp }
            let modules = try BundledWorker.modules()
            let settings = try await RelayWorkerSettings.current(for: config)
            let provisioner = RelayProvisioner(apiToken: apiToken, modules: modules)
            try await provisioner.update(config, settings: settings) { _ in }
            RelayWorkerVersion.recordDeployed(modules)
            problem = nil
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func report(_ error: Error) {
        guard isEnabled, CloudflareSetupSession.isRefusedToken(error) else {
            problem = "Couldn't update the relay: \(error.localizedDescription)"
            return
        }
        disable()
        problem = "Cloudflare refused the kept token, so it was removed. Add a new one to keep the relay up to date."
    }
}

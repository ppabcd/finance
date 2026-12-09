import Foundation

/// The Cloudflare setup in progress. It lives at app level, not in a view, because setting up
/// means hopping to the browser to create a token, and the form must still be there after.
/// The API token is the exception: it's dropped whenever the setup screen goes away.
@MainActor
final class CloudflareSetupSession: ObservableObject {
    @Published private(set) var isActive = false
    @Published var choices = CloudflareSetupChoices()
    @Published private(set) var plannedSteps: [CloudflareSetupStep] = []
    @Published private(set) var currentStep: CloudflareSetupStep?
    @Published private(set) var failure: Error?

    private let keptToken = KeptCloudflareToken()
    private let feed: RelayFeed

    init(feed: RelayFeed) {
        self.feed = feed
    }

    var isRunning: Bool { !plannedSteps.isEmpty && failure == nil }

    /// Re-entering an unfinished setup keeps what was already typed.
    func begin() {
        guard !isActive else { return }
        choices = CloudflareSetupChoices()
        choices.configuredRelayDomain = feed.relayAddress?.split(separator: "@").last.map(String.init)
        choices.keptTokenExpiresAt = keptToken.load()?.expiresAt
        isActive = true
    }

    func end() {
        isActive = false
        choices = CloudflareSetupChoices()
        backToForm()
    }

    func backToForm() {
        plannedSteps = []
        currentStep = nil
        failure = nil
    }

    func forgetToken() {
        choices.apiToken = ""
    }

    func forgetKeptToken() {
        keptToken.forget()
        choices.keptTokenExpiresAt = nil
    }

    func setUpRelay() async {
        do {
            failure = nil
            let setup = try tokenFilledChoices().validated()
            try keepTokenIfAsked(setup.apiToken)
            forgetToken()
            plannedSteps = setup.steps
            try await deploy(setup)
            end()
        } catch {
            if Self.isRefusedToken(error) { forgetKeptToken() }
            failure = error
        }
    }

    /// A token Cloudflare refuses is no use to keep. A missing permission (code 9109, worded
    /// "Invalid access token") or a wrong zone doesn't count: the token itself still works.
    static func isRefusedToken(_ error: Error) -> Bool {
        (error as? CloudflareAPIError)?.isRefusedToken ?? false
    }

    private func tokenFilledChoices() -> CloudflareSetupChoices {
        var filled = choices
        if filled.apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let kept = keptToken.load() {
            filled.apiToken = kept.token
        }
        return filled
    }

    private func keepTokenIfAsked(_ token: String) throws {
        guard choices.keepsToken, !choices.apiToken.isEmpty else { return }
        try keptToken.keep(token)
        choices.keptTokenExpiresAt = keptToken.load()?.expiresAt
    }

    private func deploy(_ setup: ValidatedCloudflareSetup) async throws {
        let modules = try BundledWorker.modules()
        let provisioner = RelayProvisioner(apiToken: setup.apiToken, modules: modules)
        if let request = setup.relay {
            try feed.adopt(try await provisioner.provision(request) { self.currentStep = $0 })
        } else {
            try await update(with: provisioner)
        }
        RelayWorkerVersion.recordDeployed(modules)
    }

    /// The sender lists are read back from the relay, so edits made in the app since setup survive.
    private func update(with provisioner: RelayProvisioner) async throws {
        guard let config = try feed.currentConfig() else { throw RelaySetupError.relayNotSetUp }
        let settings = try await RelayWorkerSettings.current(for: config)
        try await provisioner.update(config, settings: settings) { self.currentStep = $0 }
    }
}

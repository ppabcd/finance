import SwiftUI

/// One Cloudflare API token (kept for a day only if the owner asks) sets up or updates the relay.
/// All state lives in CloudflareSetupSession, so leaving for the browser to create the token loses nothing.
struct CloudflareSetupView: View {
    @EnvironmentObject private var session: CloudflareSetupSession
    @EnvironmentObject private var feed: RelayFeed
    @EnvironmentObject private var appLock: AppLock

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header
                if session.plannedSteps.isEmpty { form } else { progress }
                failureLine
            }
            .padding(16)
        }
        // The token is the one thing not kept once this screen goes away.
        .onDisappear(perform: session.forgetToken)
    }

    private var header: some View {
        HStack {
            Text("Set Up with Cloudflare").font(.headline)
            Spacer()
            Button("Cancel", action: session.end)
                .keyboardShortcut(.cancelAction)
                .disabled(session.isRunning)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            CloudflareSetupForm(choices: $session.choices)
            HStack {
                if session.choices.keptTokenExpiresAt != nil {
                    Button("Forget Kept Token", action: session.forgetKeptToken).controlSize(.small)
                }
                Spacer()
                Button(session.choices.updatesRelay ? "Update Relay" : "Set Up", action: startSetup)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(session.plannedSteps) { step in
                HStack(spacing: 6) {
                    stepSymbol(for: step).frame(width: 14)
                    Text(step.title).foregroundStyle(isPending(step) ? .secondary : .primary)
                }
                .font(.callout)
            }
            if session.failure != nil {
                Button("Back to Form", action: session.backToForm)
            }
        }
    }

    @ViewBuilder
    private func stepSymbol(for step: CloudflareSetupStep) -> some View {
        if step.rawValue < (session.currentStep?.rawValue ?? -1) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else if step == session.currentStep, session.failure == nil {
            ProgressView().controlSize(.mini)
        } else if step == session.currentStep {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        } else {
            Image(systemName: "circle").foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var failureLine: some View {
        if let failure = session.failure {
            ErrorBanner(message: failure.localizedDescription)
            if let routing = failure as? EmailRoutingDisabledError, let url = routing.dashboardURL {
                Link("Open Email Routing in Cloudflare", destination: url).font(.caption)
            }
        }
    }

    private func isPending(_ step: CloudflareSetupStep) -> Bool {
        step.rawValue > (session.currentStep?.rawValue ?? -1)
    }

    /// Starting over replaces the relay key, so it asks for the owner first.
    private func startSetup() {
        let replacesRelay = session.choices.startsOver && feed.state != .notConfigured
        Task {
            if replacesRelay, !(await appLock.confirmOwner(reason: "replace your relay setup")) { return }
            await session.setUpRelay()
        }
    }
}

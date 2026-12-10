import Foundation

/// One entry of the priority list, ready to ask.
struct RankedClient {
    let name: String
    let client: LanguageModelClient
}

/// Asks the owner's models in priority order: when one can't answer (quota used up, rate limited,
/// key refused, provider down, no network, not set up), the next one tries. An answer the model
/// gave, or a mistake in the request itself, isn't retried elsewhere.
struct PriorityClient {
    struct Answer {
        let text: String
        let answeredBy: String
        /// The entries skipped before it, with why.
        let skipped: [String]
    }

    let ranked: [RankedClient]

    func converse(_ request: ConversationRequest, tools: ToolBox) async throws -> Answer {
        try await firstAnswer { try await $0.converse(request, tools: tools) }
    }

    func complete(instructions: String, prompt: String) async throws -> Answer {
        try await firstAnswer { try await $0.complete(instructions: instructions, prompt: prompt) }
    }

    private func firstAnswer(_ ask: (LanguageModelClient) async throws -> String) async throws -> Answer {
        var skipped: [String] = []
        var lastError: Error = AssistantError.notConfigured("add a model in Settings → Assistant.")
        for entry in ranked {
            do {
                return Answer(text: try await ask(entry.client), answeredBy: entry.name, skipped: skipped)
            } catch where Self.shouldTryNext(after: error) {
                skipped.append("\(entry.name): \(error.localizedDescription)")
                lastError = error
            }
        }
        throw lastError
    }

    static func shouldTryNext(after error: Error) -> Bool {
        if error is URLError { return true }
        guard let error = error as? AssistantError else { return false }
        switch error {
        case .notConfigured, .unavailable, .refused, .insecureEndpoint, .contextTooLong, .unsupportedLanguage:
            return true
        case .provider(let status, _): return [401, 402, 403, 404, 408, 409, 429].contains(status) || status >= 500
        case .tooManySteps, .malformedReply: return false
        }
    }
}

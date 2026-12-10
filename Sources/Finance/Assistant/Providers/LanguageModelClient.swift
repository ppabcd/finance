import Foundation

/// What one answer needs: the standing instructions, the conversation so far, and the new message.
struct ConversationRequest {
    let instructions: String
    let history: [ConversationTurn]
    let message: String
}

/// A language model behind one provider. `converse` may call tools through the tool box as many
/// times as it needs (each provider runs its own loop); `complete` is one plain request.
protocol LanguageModelClient {
    func converse(_ request: ConversationRequest, tools: ToolBox) async throws -> String
    func complete(instructions: String, prompt: String) async throws -> String
}

enum AssistantError: LocalizedError, Equatable {
    case notConfigured(String)
    case unavailable(String)
    case provider(status: Int, message: String)
    case refused(String)
    case tooManySteps
    case malformedReply
    case insecureEndpoint
    case contextTooLong
    case unsupportedLanguage

    var errorDescription: String? {
        switch self {
        case .notConfigured(let what): "The assistant isn't set up yet: \(what)"
        case .unavailable(let why): why
        case .provider(let status, let message): "The provider answered \(status): \(message)"
        case .refused(let why): "The model declined to answer. \(why)"
        case .tooManySteps: "The model kept calling tools without answering, so Finance stopped it."
        case .malformedReply: "The provider's reply couldn't be read."
        case .insecureEndpoint: "Finance only sends to HTTPS endpoints, or to http on this Mac (localhost)."
        case .contextTooLong: "That didn't fit in the model's memory (its context window). Ask about a narrower "
            + "period, clear the conversation, turn off MCP tools you don't need, or put a model with a "
            + "larger context first."
        case .unsupportedLanguage: "Apple Intelligence doesn't support this language yet (Indonesian included). "
            + "Put another model first in Settings → Assistant, or write in a language it supports."
        }
    }
}

/// Sends one JSON request. A protocol so tests can answer without a network.
protocol JSONTransport {
    func post(_ body: JSONValue, to url: URL, headers: [String: String]) async throws -> JSONValue
}

struct URLSessionJSONTransport: JSONTransport {
    /// No cookies, no cache, nothing left on disk.
    private let session = URLSession(configuration: .ephemeral)

    func post(_ body: JSONValue, to url: URL, headers: [String: String]) async throws -> JSONValue {
        guard Endpoint.isAllowed(url) else { throw AssistantError.insecureEndpoint }
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.httpBody = body.encodedBody
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (responseBody, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let reply = (try? JSONValue.parse(responseBody)) ?? .null
        guard (200..<300).contains(status) else { throw Self.failure(status: status, reply: reply) }
        return reply
    }

    /// A request too long for the model is told apart, so the next, larger model can try.
    static func failure(status: Int, reply: JSONValue) -> AssistantError {
        let message = errorMessage(in: reply) ?? "no details"
        let lowered = message.lowercased()
        let tooLong = ["context", "too long", "too many tokens", "maximum length"].contains { lowered.contains($0) }
        return (status == 400 || status == 413) && tooLong ? .contextTooLong : .provider(status: status, message: message)
    }

    /// Anthropic and OpenAI-style errors both put the message at error.message.
    private static func errorMessage(in reply: JSONValue) -> String? {
        reply["error"]?["message"]?.stringValue ?? reply["error"]?.stringValue ?? reply["message"]?.stringValue
    }
}

enum Endpoint {
    /// HTTPS anywhere; plain HTTP only to this Mac, so a key never crosses the network unencrypted.
    static func isAllowed(_ url: URL) -> Bool {
        if url.scheme == "https" { return true }
        guard url.scheme == "http", let host = url.host() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    static func url(_ base: String, appending path: String) throws -> URL {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let url = URL(string: trimmed + "/" + path), isAllowed(url) else { throw AssistantError.insecureEndpoint }
        return url
    }
}

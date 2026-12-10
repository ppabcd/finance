import Foundation

/// Any provider with an OpenAI-style Chat Completions endpoint: OpenAI, DeepSeek, OpenRouter,
/// Ollama, or another the owner names.
struct OpenAICompatibleClient: LanguageModelClient {
    static let maxSteps = 30

    let apiKey: String?
    let model: String
    let baseURL: String
    var transport: JSONTransport = URLSessionJSONTransport()

    func converse(_ request: ConversationRequest, tools: ToolBox) async throws -> String {
        var messages = history(of: request)
        let toolList = await tools.definitions.map(Self.toolJSON)
        for _ in 0..<Self.maxSteps {
            let message = try await send(messages: messages, tools: toolList)
            messages.append(Self.replayable(message))
            let calls = message["tool_calls"]?.arrayValue ?? []
            guard !calls.isEmpty else { return Self.text(of: message) }
            messages += await results(of: calls, tools: tools)
        }
        throw AssistantError.tooManySteps
    }

    func complete(instructions: String, prompt: String) async throws -> String {
        let messages: [JSONValue] = [
            ["role": "system", "content": .string(instructions)], ["role": "user", "content": .string(prompt)],
        ]
        return Self.text(of: try await send(messages: messages, tools: []))
    }

    func requestBody(messages: [JSONValue], tools: [JSONValue]) -> JSONValue {
        var body: [String: JSONValue] = ["model": .string(model), "messages": .array(messages)]
        if !tools.isEmpty { body["tools"] = .array(tools) }
        return .object(body)
    }

    private func send(messages: [JSONValue], tools: [JSONValue]) async throws -> JSONValue {
        guard !model.isEmpty else { throw AssistantError.notConfigured("choose a model in Settings → Assistant.") }
        let headers = apiKey.map { ["Authorization": "Bearer \($0)"] } ?? [:]
        let url = try Endpoint.url(baseURL, appending: "chat/completions")
        let reply = try await transport.post(requestBody(messages: messages, tools: tools), to: url, headers: headers)
        guard let message = reply["choices"]?.arrayValue?.first?["message"] else { throw AssistantError.malformedReply }
        return message
    }

    private func history(of request: ConversationRequest) -> [JSONValue] {
        let earlier: [JSONValue] = request.history.map { turn in
            ["role": turn.speaker == .owner ? "user" : "assistant", "content": .string(turn.text)]
        }
        return [["role": "system", "content": .string(request.instructions)]] + earlier
            + [["role": "user", "content": .string(request.message)]]
    }

    private func results(of calls: [JSONValue], tools: ToolBox) async -> [JSONValue] {
        var results: [JSONValue] = []
        for call in calls {
            let name = call["function"]?["name"]?.stringValue ?? ""
            let arguments = (call["function"]?["arguments"]?.stringValue).flatMap { try? JSONValue.parse($0) }
            let outcome = await tools.call(name: name, arguments: arguments ?? [:])
            let text = outcome.isError ? "Error: \(outcome.text)" : outcome.text
            results.append(["role": "tool", "tool_call_id": call["id"] ?? "", "content": .string(text)])
        }
        return results
    }

    /// DeepSeek's reasoning text must not be sent back, and others ignore it.
    static func replayable(_ message: JSONValue) -> JSONValue {
        guard var members = message.objectValue else { return message }
        members["reasoning_content"] = nil
        members["reasoning"] = nil
        return .object(members)
    }

    static func toolJSON(_ tool: ToolDefinition) -> JSONValue {
        [
            "type": "function",
            "function": ["name": .string(tool.name), "description": .string(tool.description), "parameters": tool.inputSchema],
        ]
    }

    static func text(of message: JSONValue) -> String {
        (message["content"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

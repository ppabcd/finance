import Foundation

/// Claude through Anthropic's Messages API (raw HTTP: there is no official Swift SDK).
/// Assistant turns are sent back exactly as they came, thinking blocks included.
struct AnthropicClient: LanguageModelClient {
    static let apiVersion = "2026-10-21"
    static let maxSteps = 30
    /// Models that take server-side refusal fallbacks; others would reject the parameter.
    private static let fallbackModels: Set<String> = [
        "claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5",
    ]
    private static let effortModelPrefixes = [
        "claude-fable-", "claude-mythos-", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7",
        "claude-sonnet-5", "claude-haiku-5",
    ]

    let apiKey: String
    let model: String
    var baseURL = ModelProviderKind.anthropic.defaultBaseURL
    var transport: JSONTransport = URLSessionJSONTransport()

    func converse(_ request: ConversationRequest, tools: ToolBox) async throws -> String {
        var messages = history(of: request)
        let toolList = await tools.definitions.map(Self.toolJSON)
        for _ in 0..<Self.maxSteps {
            let reply = try await send(system: request.instructions, messages: messages, tools: toolList)
            let content = reply["content"] ?? []
            messages.append(["role": "assistant", "content": content])
            let uses = (content.arrayValue ?? []).filter { $0["type"]?.stringValue == "tool_use" }
            guard reply["stop_reason"]?.stringValue == "tool_use", !uses.isEmpty else { return Self.text(of: content) }
            messages.append(["role": "user", "content": .array(await results(of: uses, tools: tools))])
        }
        throw AssistantError.tooManySteps
    }

    func complete(instructions: String, prompt: String) async throws -> String {
        let messages: [JSONValue] = [["role": "user", "content": .string(prompt)]]
        let reply = try await send(system: instructions, messages: messages, tools: [])
        return Self.text(of: reply["content"] ?? [])
    }

    func requestBody(system: String, messages: [JSONValue], tools: [JSONValue]) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(model), "max_tokens": 16000, "system": .string(system), "messages": .array(messages),
        ]
        if !tools.isEmpty { body["tools"] = .array(tools) }
        if Self.effortModelPrefixes.contains(where: model.hasPrefix) { body["output_config"] = ["effort": "medium"] }
        if Self.fallbackModels.contains(model) { body["fallbacks"] = "default" }
        return .object(body)
    }

    private func send(system: String, messages: [JSONValue], tools: [JSONValue]) async throws -> JSONValue {
        var headers = ["x-api-key": apiKey, "anthropic-version": Self.apiVersion]
        if Self.fallbackModels.contains(model) { headers["anthropic-beta"] = "server-side-fallback-2026-07-01" }
        let body = requestBody(system: system, messages: messages, tools: tools)
        let reply = try await transport.post(body, to: Endpoint.url(baseURL, appending: "v1/messages"), headers: headers)
        if reply["stop_reason"]?.stringValue == "refusal" {
            throw AssistantError.refused(reply["stop_details"]?["explanation"]?.stringValue ?? "")
        }
        return reply
    }

    private func history(of request: ConversationRequest) -> [JSONValue] {
        let earlier: [JSONValue] = request.history.map { turn in
            ["role": turn.speaker == .owner ? "user" : "assistant", "content": .string(turn.text)]
        }
        return earlier + [["role": "user", "content": .string(request.message)]]
    }

    /// Every tool result goes back in one user message, in the order the calls came.
    private func results(of uses: [JSONValue], tools: ToolBox) async -> [JSONValue] {
        var results: [JSONValue] = []
        for use in uses {
            let name = use["name"]?.stringValue ?? ""
            let outcome = await tools.call(name: name, arguments: use["input"] ?? [:])
            results.append([
                "type": "tool_result", "tool_use_id": use["id"] ?? "",
                "content": .string(outcome.text), "is_error": .bool(outcome.isError),
            ])
        }
        return results
    }

    static func toolJSON(_ tool: ToolDefinition) -> JSONValue {
        ["name": .string(tool.name), "description": .string(tool.description), "input_schema": tool.inputSchema]
    }

    static func text(of content: JSONValue) -> String {
        (content.arrayValue ?? [])
            .filter { $0["type"]?.stringValue == "text" }
            .compactMap { $0["text"]?.stringValue }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import CryptoKit
import Foundation
@testable import Finance

/// Answers posts from a script, in order, and keeps what was sent.
final class ScriptedTransport: JSONTransport {
    var replies: [Result<JSONValue, Error>]
    private(set) var bodies: [JSONValue] = []
    private(set) var headers: [[String: String]] = []

    init(_ replies: [Result<JSONValue, Error>]) {
        self.replies = replies
    }

    func post(_ body: JSONValue, to url: URL, headers: [String: String]) async throws -> JSONValue {
        bodies.append(body)
        self.headers.append(headers)
        guard !replies.isEmpty else { throw AssistantError.malformedReply }
        return try replies.removeFirst().get()
    }
}

/// One read-only tool (echo) and one that changes something (erase).
@MainActor
final class SampleTools: ToolSource {
    private(set) var calls: [String] = []

    let definitions = [
        ToolDefinition(name: "echo", description: "Echo", inputSchema: ["type": "object"], isReadOnly: true, origin: "Test", originalName: "echo"),
        ToolDefinition(name: "erase", description: "Erase", inputSchema: ["type": "object"], isReadOnly: false, origin: "Test", originalName: "erase"),
    ]

    func call(_ tool: ToolDefinition, arguments: JSONValue) async -> ToolResult {
        calls.append(tool.name)
        return ToolResult(text: "\(tool.name):\(arguments["text"]?.stringValue ?? "")", isError: false)
    }
}

/// Fails or answers with a fixed text.
struct FixedClient: LanguageModelClient {
    let outcome: Result<String, AssistantError>

    func converse(_ request: ConversationRequest, tools: ToolBox) async throws -> String {
        try outcome.get()
    }

    func complete(instructions: String, prompt: String) async throws -> String {
        try outcome.get()
    }
}

final class TestKeyStore: LedgerKeyStore {
    private var key: SymmetricKey?

    func existingKey() throws -> SymmetricKey? { key }

    func newKey() throws -> SymmetricKey {
        let created = SymmetricKey(size: .bits256)
        key = created
        return created
    }
}

/// An MCP server played from a script of responses, by method.
final class ScriptedMCPTransport: MCPTransport {
    var responses: [String: JSONValue]
    private(set) var methods: [String] = []

    init(_ responses: [String: JSONValue]) {
        self.responses = responses
    }

    func exchange(_ request: JSONValue) async throws -> JSONValue {
        let method = request["method"]?.stringValue ?? ""
        methods.append(method)
        return ["jsonrpc": "2.0", "id": request["id"] ?? .null, "result": responses[method] ?? [:]]
    }

    func notify(_ notification: JSONValue) async throws {
        methods.append(notification["method"]?.stringValue ?? "")
    }

    func close() {}
}

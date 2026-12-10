import Foundation

/// A tool one MCP server offers, as it describes it. Its description is the server's text: the model
/// reads it, but it never changes what Finance lets a tool do without asking.
struct MCPTool: Equatable, Identifiable {
    let name: String
    let description: String
    let inputSchema: JSONValue
    /// The server's own hint that the tool only reads. Without it, every call asks the owner.
    let isReadOnly: Bool

    var id: String { name }

    init(_ listed: JSONValue) {
        name = listed["name"]?.stringValue ?? ""
        description = listed["description"]?.stringValue ?? listed["title"]?.stringValue ?? ""
        inputSchema = listed["inputSchema"] ?? ["type": "object", "properties": [:]]
        isReadOnly = listed["annotations"]?["readOnlyHint"]?.boolValue ?? false
    }
}

/// One started MCP server: initialized, with its tools listed.
final class MCPConnection {
    private static let maxPages = 20

    let transport: MCPTransport
    private var nextID = 0

    init(transport: MCPTransport) {
        self.transport = transport
    }

    static func open(_ config: MCPServerConfig, tokens: MCPTokenStore) async throws -> MCPConnection {
        let transport: MCPTransport = config.transport == .stdio
            ? try MCPStdioTransport(config: config)
            : try MCPHTTPTransport(config: config, token: MCPAccessToken(server: config.id, store: tokens))
        let connection = MCPConnection(transport: transport)
        do {
            try await connection.initialize()
        } catch {
            transport.close()
            throw error
        }
        return connection
    }

    func initialize() async throws {
        _ = try await request("initialize", [
            "protocolVersion": .string(MCPHTTPTransport.currentProtocolVersion),
            "capabilities": [:],
            "clientInfo": ["name": "Finance", "version": "1.0"],
        ])
        try await transport.notify(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    func listTools() async throws -> [MCPTool] {
        var tools: [MCPTool] = []
        var cursor: JSONValue = .null
        for _ in 0..<Self.maxPages {
            let page = try await request("tools/list", cursor == .null ? [:] : ["cursor": cursor])
            tools += (page["tools"]?.arrayValue ?? []).map(MCPTool.init).filter { !$0.name.isEmpty }
            cursor = page["nextCursor"] ?? .null
            if cursor == .null { break }
        }
        return tools
    }

    func callTool(_ name: String, arguments: JSONValue) async throws -> ToolResult {
        let result = try await request("tools/call", ["name": .string(name), "arguments": arguments])
        let text = (result["content"]?.arrayValue ?? []).map(Self.text(of:)).joined(separator: "\n")
        let structured = result["structuredContent"].map(\.encodedText)
        return ToolResult(text: text.isEmpty ? structured ?? "(no output)" : text, isError: result["isError"]?.boolValue ?? false)
    }

    func close() {
        transport.close()
    }

    private func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        nextID += 1
        let message: JSONValue = ["jsonrpc": "2.0", "id": .number(Double(nextID)), "method": .string(method), "params": params]
        return try JSONRPC.result(of: try await transport.exchange(message))
    }

    /// Text as is; other content (images, resources) only named, since the assistant reads text.
    private static func text(of content: JSONValue) -> String {
        if let text = content["text"]?.stringValue { return text }
        if let resource = content["resource"], let text = resource["text"]?.stringValue { return text }
        return "[\(content["type"]?.stringValue ?? "content") omitted]"
    }
}

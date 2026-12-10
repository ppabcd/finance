import Foundation

/// The tools of one connected MCP server, as the assistant's tool box sees them. Tools the owner
/// turned off are left out.
@MainActor
final class MCPToolSource: ToolSource {
    let config: MCPServerConfig
    let tools: [MCPTool]
    private let connection: MCPConnection

    init(config: MCPServerConfig, tools: [MCPTool], connection: MCPConnection) {
        self.config = config
        self.tools = tools
        self.connection = connection
    }

    var definitions: [ToolDefinition] {
        tools.filter { !config.disabledTools.contains($0.name) }.map { tool in
            ToolDefinition(
                name: ToolName.forMCP(server: config.name, tool: tool.name),
                description: tool.description, inputSchema: tool.inputSchema,
                isReadOnly: tool.isReadOnly, origin: config.name, originalName: tool.name
            )
        }
    }

    func call(_ tool: ToolDefinition, arguments: JSONValue) async -> ToolResult {
        do {
            return try await connection.callTool(tool.originalName, arguments: arguments)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    func close() {
        connection.close()
    }
}

/// Starts the owner's MCP servers when the assistant first needs them and keeps them until the app
/// locks or the settings change. A server that fails is reported and skipped.
@MainActor
final class MCPHub: ObservableObject {
    enum ServerState: Equatable {
        case connected([MCPTool])
        case failed(String)
    }

    @Published private(set) var states: [UUID: ServerState] = [:]
    private var connected: [UUID: MCPToolSource] = [:]

    /// Sources for every enabled server, connecting the ones not running yet.
    func sources(for configs: [MCPServerConfig]) async -> [ToolSource] {
        var sources: [ToolSource] = []
        for config in configs where config.isEnabled {
            if let source = await source(for: config) { sources.append(source) }
        }
        return sources
    }

    /// Connects (again) to list a server's tools, for the settings.
    func inspect(_ config: MCPServerConfig) async {
        disconnect(config.id)
        _ = await source(for: config)
    }

    func disconnect(_ id: UUID) {
        connected.removeValue(forKey: id)?.close()
        states[id] = nil
    }

    func disconnectAll() {
        connected.values.forEach { $0.close() }
        connected = [:]
        states = [:]
    }

    private func source(for config: MCPServerConfig) async -> MCPToolSource? {
        if let existing = connected[config.id], existing.config == config { return existing }
        disconnect(config.id)
        do {
            let connection = try await MCPConnection.open(config)
            let tools = try await connection.listTools()
            let source = MCPToolSource(config: config, tools: tools, connection: connection)
            connected[config.id] = source
            states[config.id] = .connected(tools)
            return source
        } catch {
            states[config.id] = .failed(error.localizedDescription)
            return nil
        }
    }
}

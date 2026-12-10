import Foundation

/// A tool the model may call: one of Finance's own, or one an MCP server offers.
struct ToolDefinition: Equatable {
    /// The name the model sees: letters, digits, _ and - only, at most 64 characters.
    let name: String
    let description: String
    /// A JSON Schema object for the arguments.
    let inputSchema: JSONValue
    /// True when calling it only reads. Anything else waits for the owner's approval.
    let isReadOnly: Bool
    /// "Finance", or the MCP server's name.
    let origin: String
    /// The tool's own name at its origin, for showing and for MCP calls.
    let originalName: String
}

struct ToolResult: Equatable {
    let text: String
    let isError: Bool

    static func failure(_ message: String) -> ToolResult {
        ToolResult(text: message, isError: true)
    }
}

/// Something that runs tools: Finance's ledger tools, or one connected MCP server.
@MainActor
protocol ToolSource: AnyObject {
    var definitions: [ToolDefinition] { get }
    func call(_ tool: ToolDefinition, arguments: JSONValue) async -> ToolResult
}

/// A tool call that changes something, waiting for the owner to allow it.
struct ToolApprovalRequest: Identifiable, Equatable {
    let id = UUID()
    let tool: ToolDefinition
    let arguments: JSONValue
}

enum ToolApproval {
    case once
    case always
    case denied
}

/// The tools one answer may use. Read-only tools run at once; any other tool asks the owner first
/// (unless they allowed it before), and a denied call tells the model so.
@MainActor
final class ToolBox: ObservableObject {
    @Published private(set) var pendingApproval: ToolApprovalRequest?
    /// The tools used while answering, for the conversation's activity lines.
    @Published private(set) var usedTools: [String] = []

    private var sources: [ToolSource] = []
    private var preapproved: Set<String> = []
    private var approvalWaiter: CheckedContinuation<ToolApproval, Never>?
    var onAlwaysAllow: (ToolDefinition) -> Void = { _ in }

    var definitions: [ToolDefinition] {
        sources.flatMap(\.definitions)
    }

    func use(_ sources: [ToolSource], preapproved: Set<String>) {
        self.sources = sources
        self.preapproved = preapproved
        usedTools = []
    }

    func call(name: String, arguments: JSONValue) async -> ToolResult {
        guard let (source, tool) = locate(name) else { return .failure("There is no tool named \(name).") }
        usedTools.append(tool.origin == "Finance" ? tool.originalName : "\(tool.origin): \(tool.originalName)")
        guard await isAllowed(tool, arguments: arguments) else {
            return .failure("The owner declined this call. Don't retry it; say what you would have done instead.")
        }
        return await source.call(tool, arguments: arguments)
    }

    func answer(_ approval: ToolApproval) {
        pendingApproval = nil
        approvalWaiter?.resume(returning: approval)
        approvalWaiter = nil
    }

    /// Stops waiting for an approval nobody will give, e.g. when the app locks.
    func cancelPending() {
        if approvalWaiter != nil { answer(.denied) }
    }

    private func locate(_ name: String) -> (ToolSource, ToolDefinition)? {
        for source in sources {
            if let tool = source.definitions.first(where: { $0.name == name }) { return (source, tool) }
        }
        return nil
    }

    private func isAllowed(_ tool: ToolDefinition, arguments: JSONValue) async -> Bool {
        if tool.isReadOnly || preapproved.contains(tool.name) { return true }
        cancelPending()
        let approval = await withCheckedContinuation { waiter in
            approvalWaiter = waiter
            pendingApproval = ToolApprovalRequest(tool: tool, arguments: arguments)
        }
        if approval == .always {
            preapproved.insert(tool.name)
            onAlwaysAllow(tool)
        }
        return approval != .denied
    }
}

enum ToolName {
    /// A name every provider accepts: `mcp_<server>_<tool>`, cut to 64 characters.
    static func forMCP(server: String, tool: String) -> String {
        String("mcp_\(sanitized(server))_\(sanitized(tool))".prefix(64))
    }

    static func sanitized(_ name: String) -> String {
        let allowed = name.map { $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "-" ? $0 : "_" }
        return String(allowed)
    }
}

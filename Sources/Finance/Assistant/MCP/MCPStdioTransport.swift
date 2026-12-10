import Foundation

/// An MCP server Finance starts as a program on this Mac, talking newline-delimited JSON-RPC over
/// its standard input and output. It runs with the owner's rights, so only servers the owner added.
final class MCPStdioTransport: MCPTransport {
    private static let timeout: TimeInterval = 60
    /// Apps opened from the Dock get a short PATH; programs installed with Homebrew or npm live here.
    private static let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let pending = MCPPendingRequests()
    private let lock = NSLock()
    private var buffer = Data()

    init(config: MCPServerConfig) throws {
        guard !config.command.isEmpty else { throw MCPError.launchFailed("no command given.") }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [config.command] + config.arguments
        process.environment = Self.environment(adding: config.environment)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in self?.receive(handle.availableData) }
        process.terminationHandler = { [weak self] _ in self?.pending.failAll(MCPError.closed) }
        do {
            try process.run()
        } catch {
            throw MCPError.launchFailed(error.localizedDescription)
        }
    }

    func exchange(_ request: JSONValue) async throws -> JSONValue {
        guard let id = JSONRPC.id(of: request) else { throw MCPError.badResponse }
        return try await pending.wait(for: id, timeout: Self.timeout) { try write(request) }
    }

    func notify(_ notification: JSONValue) async throws {
        try write(notification)
    }

    func close() {
        output.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
        pending.failAll(MCPError.closed)
    }

    private func write(_ message: JSONValue) throws {
        guard process.isRunning else { throw MCPError.closed }
        try input.fileHandleForWriting.write(contentsOf: Data((message.encodedText + "\n").utf8))
    }

    private func receive(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        for line in completeLines(after: chunk) {
            guard let message = try? JSONValue.parse(line) else { continue }
            route(message)
        }
    }

    private func completeLines(after chunk: Data) -> [Data] {
        lock.withLock {
            buffer.append(chunk)
            var lines: [Data] = []
            while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                lines.append(buffer[buffer.startIndex..<newline])
                buffer.removeSubrange(buffer.startIndex...newline)
            }
            return lines
        }
    }

    /// Responses go to their waiting request; a server's ping is answered; other server requests
    /// (sampling, roots) are declined, since Finance offers neither.
    private func route(_ message: JSONValue) {
        if JSONRPC.isResponse(message), let id = JSONRPC.id(of: message) {
            return pending.resolve(id, with: .success(message))
        }
        guard let id = message["id"], let method = message["method"]?.stringValue else { return }
        let reply: JSONValue = method == "ping"
            ? ["jsonrpc": "2.0", "id": id, "result": [:]]
            : ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": .string("Finance doesn't offer \(method)")]]
        try? write(reply)
    }

    private static func environment(adding extra: [String: String]) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let path = environment["PATH"].map { $0.split(separator: ":").map(String.init) } ?? []
        environment["PATH"] = (path + extraPaths.filter { !path.contains($0) }).joined(separator: ":")
        return environment.merging(extra) { _, configured in configured }
    }
}

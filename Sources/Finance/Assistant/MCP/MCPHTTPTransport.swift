import Foundation

/// An MCP server reached over Streamable HTTP: each message is a POST, answered with JSON or with
/// a short event stream holding the response.
final class MCPHTTPTransport: MCPTransport {
    private static let protocolVersion = "2025-06-18"

    private let url: URL
    private let headers: [String: String]
    private let session = URLSession(configuration: .ephemeral)
    private var sessionID: String?

    init(config: MCPServerConfig) throws {
        guard let url = URL(string: config.url), Endpoint.isAllowed(url) else { throw AssistantError.insecureEndpoint }
        self.url = url
        headers = config.headers
    }

    func exchange(_ request: JSONValue) async throws -> JSONValue {
        let (body, response) = try await post(request)
        if let id = response.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionID = id }
        let messages = Self.messages(in: body, contentType: response.value(forHTTPHeaderField: "Content-Type") ?? "")
        let wanted = JSONRPC.id(of: request)
        guard let reply = messages.first(where: { JSONRPC.isResponse($0) && JSONRPC.id(of: $0) == wanted }) else {
            throw MCPError.badResponse
        }
        return reply
    }

    func notify(_ notification: JSONValue) async throws {
        _ = try await post(notification)
    }

    func close() {
        session.invalidateAndCancel()
    }

    private func post(_ message: JSONValue) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpBody = message.encodedBody
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (body, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MCPError.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw MCPError.http(http.statusCode) }
        return (body, http)
    }

    /// The JSON-RPC messages in a reply: the body itself, or each `data:` of an event stream.
    static func messages(in body: Data, contentType: String) -> [JSONValue] {
        guard contentType.contains("text/event-stream") else {
            return (try? JSONValue.parse(body)).map { [$0] } ?? []
        }
        return String(decoding: body, as: UTF8.self)
            .components(separatedBy: "\n\n")
            .map { event in
                event.split(separator: "\n")
                    .filter { $0.hasPrefix("data:") }
                    .map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }
                    .joined(separator: "\n")
            }
            .compactMap { try? JSONValue.parse($0) }
    }

    static var currentProtocolVersion: String { protocolVersion }
}

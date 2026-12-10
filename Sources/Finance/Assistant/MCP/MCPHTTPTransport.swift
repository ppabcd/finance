import Foundation

/// An MCP server reached over Streamable HTTP: each message is a POST, answered with JSON or with
/// a short event stream holding the response.
final class MCPHTTPTransport: MCPTransport {
    private static let protocolVersion = "2025-06-18"

    private let url: URL
    private let headers: [String: String]
    /// The signed-in token, when the owner used Sign In rather than typing a header.
    private let token: MCPAccessToken?
    private let session = URLSession(configuration: .ephemeral)
    private var sessionID: String?

    init(config: MCPServerConfig, token: MCPAccessToken? = nil) throws {
        guard let url = URL(string: config.url), Endpoint.isAllowed(url) else { throw AssistantError.insecureEndpoint }
        self.url = url
        headers = config.headers
        self.token = token
    }

    private var hasTypedAuthorization: Bool {
        headers.keys.contains { $0.caseInsensitiveCompare("Authorization") == .orderedSame }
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

    /// Sends with the signed-in token; after a 401, refreshes it once and tries again.
    private func post(_ message: JSONValue) async throws -> (Data, HTTPURLResponse) {
        let bearer = hasTypedAuthorization ? nil : try await token?.current()
        let first = try await send(message, bearer: bearer)
        guard first.1.statusCode == 401, bearer != nil, let renewed = await token?.refreshAfterRejection() else {
            return try checked(first)
        }
        return try checked(try await send(message, bearer: renewed))
    }

    private func checked(_ reply: (Data, HTTPURLResponse)) throws -> (Data, HTTPURLResponse) {
        let status = reply.1.statusCode
        if status == 401 { throw unauthorized(reply.1) }
        guard (200..<300).contains(status) else { throw MCPError.http(status) }
        return reply
    }

    private func send(_ message: JSONValue, bearer: String?) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpBody = message.encodedBody
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        var sent = headers
        if let bearer { sent["Authorization"] = "Bearer \(bearer)" }
        sent.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (body, response) = try await session.data(for: request, delegate: RedirectKeepingHeaders(headers: sent))
        guard let http = response as? HTTPURLResponse else { throw MCPError.badResponse }
        return (body, http)
    }

    private func unauthorized(_ response: HTTPURLResponse) -> MCPError {
        let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
        return .unauthorized(sentToken: hasTypedAuthorization, challenge: challenge)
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

/// Follows a redirect on the same host with the owner's headers still set: URLSession drops
/// Authorization on a redirect, so a server that moves /mcp to /mcp/ would see no token.
private final class RedirectKeepingHeaders: NSObject, URLSessionTaskDelegate {
    private let headers: [String: String]

    init(headers: [String: String]) {
        self.headers = headers
    }

    // strict-rules: ignore KR005 URLSessionTaskDelegate fixes this signature
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let original = task.originalRequest?.url, let target = request.url,
              original.host() == target.host(), Endpoint.isAllowed(target)
        else { return request }
        var kept = request
        headers.forEach { kept.setValue($0.value, forHTTPHeaderField: $0.key) }
        return kept
    }
}

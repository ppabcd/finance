import Foundation

/// How JSON-RPC messages reach one MCP server.
protocol MCPTransport: AnyObject {
    /// Sends a request and waits for the response with the same id.
    func exchange(_ request: JSONValue) async throws -> JSONValue
    /// Sends a notification, which gets no response.
    func notify(_ notification: JSONValue) async throws
    func close()
}

enum MCPError: LocalizedError, Equatable {
    case launchFailed(String)
    case closed
    case timedOut
    case http(Int)
    /// 401: the server wants a sign-in (OAuth), or refused the token it got. `challenge` is its
    /// WWW-Authenticate header, which says where to sign in.
    case unauthorized(sentToken: Bool, challenge: String)
    case server(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .launchFailed(let why): "The MCP server couldn't start: \(why)"
        case .closed: "The MCP server stopped."
        case .timedOut: "The MCP server didn't answer in time."
        case .http(let status): "The MCP server answered HTTP \(status)."
        case .unauthorized(let sentToken, _): Self.unauthorizedMessage(sentToken: sentToken)
        case .server(let message): "The MCP server reported: \(message)"
        case .badResponse: "The MCP server's answer couldn't be read."
        }
    }
}

/// Requests waiting for their responses, by JSON-RPC id. Responses arrive on another thread.
final class MCPPendingRequests {
    private let lock = NSLock()
    private var waiting: [String: CheckedContinuation<JSONValue, Error>] = [:]

    func wait(for id: String, timeout: TimeInterval, send: () throws -> Void) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock { waiting[id] = continuation }
            do {
                try send()
            } catch {
                resolve(id, with: .failure(error))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.resolve(id, with: .failure(MCPError.timedOut))
            }
        }
    }

    func resolve(_ id: String, with outcome: Result<JSONValue, Error>) {
        let continuation = lock.withLock { waiting.removeValue(forKey: id) }
        continuation?.resume(with: outcome)
    }

    func failAll(_ error: Error) {
        let all = lock.withLock {
            defer { waiting = [:] }
            return Array(waiting.values)
        }
        all.forEach { $0.resume(throwing: error) }
    }
}

extension MCPError {
    /// A 401 the owner can fix by signing in, rather than one for a token they typed.
    var wantsSignIn: Bool {
        guard case .unauthorized(let sentToken, _) = self else { return false }
        return !sentToken
    }

    var challenge: String? {
        guard case .unauthorized(_, let challenge) = self else { return nil }
        return challenge
    }

    private static func unauthorizedMessage(sentToken: Bool) -> String {
        if sentToken {
            return "The MCP server refused the token in Headers (401). Check it's current and written as "
                + "\"Authorization: Bearer <token>\", or remove it and use Sign In."
        }
        return "This MCP server needs you to sign in (401). Use Sign In to log in through your browser."
    }
}

enum JSONRPC {
    static func id(of message: JSONValue) -> String? {
        switch message["id"] {
        case .string(let id): id
        case .number(let id): String(Int(id))
        default: nil
        }
    }

    /// The result, or the server's error as a thrown MCPError.
    static func result(of response: JSONValue) throws -> JSONValue {
        if let error = response["error"] {
            throw MCPError.server(error["message"]?.stringValue ?? "error \(error["code"]?.numberValue ?? 0)")
        }
        guard let result = response["result"] else { throw MCPError.badResponse }
        return result
    }

    static func isResponse(_ message: JSONValue) -> Bool {
        message["method"] == nil && (message["result"] != nil || message["error"] != nil)
    }
}

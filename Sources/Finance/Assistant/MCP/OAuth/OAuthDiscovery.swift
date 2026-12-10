import Foundation

/// Where an MCP server sends people to sign in, as its metadata says (MCP authorization:
/// RFC 9728 protected-resource metadata, then RFC 8414 authorization-server metadata).
struct AuthorizationServer: Codable, Equatable {
    let authorizationEndpoint: URL
    let tokenEndpoint: URL
    let registrationEndpoint: URL?
    let scopes: [String]
}

enum OAuthError: LocalizedError, Equatable {
    case noMetadata
    case insecureEndpoint
    case noClientID
    case stateMismatch
    case denied(String)
    case tokenRefused(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .noMetadata: "The server doesn't say where to sign in."
        case .insecureEndpoint: "The server's sign-in pages aren't on HTTPS, so Finance won't use them."
        case .noClientID: "This server doesn't register apps by itself. Create an OAuth app there and enter its client ID in Edit…"
        case .stateMismatch: "The sign-in answer didn't match the request, so it was ignored."
        case .denied(let why): "Sign-in was cancelled or refused: \(why)"
        case .tokenRefused(let why): "The server didn't give a token: \(why)"
        case .timedOut: "Sign-in wasn't finished within 5 minutes."
        }
    }
}

/// Plain HTTP calls for sign-in, through an ephemeral session (no cookies, nothing on disk).
protocol OAuthHTTP {
    func get(_ url: URL) async throws -> (JSONValue, Int)
    func post(_ url: URL, form: [String: String]) async throws -> (JSONValue, Int)
    func post(_ url: URL, json: JSONValue) async throws -> (JSONValue, Int)
}

struct URLSessionOAuthHTTP: OAuthHTTP {
    private let session = URLSession(configuration: .ephemeral)

    func get(_ url: URL) async throws -> (JSONValue, Int) {
        try await send(URLRequest(url: url, timeoutInterval: 30))
    }

    func post(_ url: URL, form: [String: String]) async throws -> (JSONValue, Int) {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(FormEncoding.encoded(form).utf8)
        return try await send(request)
    }

    func post(_ url: URL, json: JSONValue) async throws -> (JSONValue, Int) {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = json.encodedBody
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> (JSONValue, Int) {
        guard let url = request.url, Endpoint.isAllowed(url) else { throw OAuthError.insecureEndpoint }
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (body, response) = try await session.data(for: request)
        return ((try? JSONValue.parse(body)) ?? .null, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

enum FormEncoding {
    private static let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    static func encoded(_ form: [String: String]) -> String {
        form.sorted { $0.key < $1.key }
            .map { escaped($0.key) + "=" + escaped($0.value) }
            .joined(separator: "&")
    }

    static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }
}

struct OAuthDiscovery {
    let http: OAuthHTTP

    /// Follows the server's 401 hint (resource_metadata) or the well-known path to its sign-in server.
    func authorizationServer(for server: URL, challenge: String?) async throws -> AuthorizationServer {
        let issuer = try await issuer(for: server, challenge: challenge)
        for candidate in Self.metadataURLs(for: issuer) {
            guard let (metadata, status) = try? await http.get(candidate), status == 200 else { continue }
            if let found = Self.authorizationServer(from: metadata) { return found }
        }
        throw OAuthError.noMetadata
    }

    private func issuer(for server: URL, challenge: String?) async throws -> URL {
        let hinted = challenge.flatMap(Self.resourceMetadataURL(in:))
        let fallback = Self.origin(of: server)?.appending(path: ".well-known/oauth-protected-resource")
        for candidate in [hinted, fallback].compactMap({ $0 }) {
            guard let (metadata, status) = try? await http.get(candidate), status == 200 else { continue }
            if let first = metadata["authorization_servers"]?.arrayValue?.first?.stringValue, let url = URL(string: first) {
                return url
            }
        }
        // Older servers are their own authorization server.
        guard let origin = Self.origin(of: server) else { throw OAuthError.noMetadata }
        return origin
    }

    static func resourceMetadataURL(in challenge: String) -> URL? {
        guard let range = challenge.range(of: "resource_metadata=\"") else { return nil }
        let rest = challenge[range.upperBound...]
        return rest.firstIndex(of: "\"").flatMap { URL(string: String(rest[..<$0])) }
    }

    /// RFC 8414 puts a path issuer's metadata after the well-known part; OpenID after the issuer.
    static func metadataURLs(for issuer: URL) -> [URL] {
        guard let origin = origin(of: issuer) else { return [] }
        let path = issuer.path() == "/" ? "" : issuer.path()
        return [
            URL(string: origin.absoluteString + "/.well-known/oauth-authorization-server" + path),
            URL(string: origin.absoluteString + "/.well-known/openid-configuration" + path),
            URL(string: issuer.absoluteString.trimmingCharacters(in: ["/"]) + "/.well-known/openid-configuration"),
        ].compactMap { $0 }
    }

    static func authorizationServer(from metadata: JSONValue) -> AuthorizationServer? {
        guard let authorize = metadata["authorization_endpoint"]?.stringValue.flatMap(URL.init(string:)),
              let token = metadata["token_endpoint"]?.stringValue.flatMap(URL.init(string:)),
              Endpoint.isAllowed(authorize), Endpoint.isAllowed(token)
        else { return nil }
        return AuthorizationServer(
            authorizationEndpoint: authorize, tokenEndpoint: token,
            registrationEndpoint: metadata["registration_endpoint"]?.stringValue.flatMap(URL.init(string:)),
            scopes: (metadata["scopes_supported"]?.arrayValue ?? []).compactMap(\.stringValue)
        )
    }

    static func origin(of url: URL) -> URL? {
        guard let scheme = url.scheme, let host = url.host() else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        return URL(string: "\(scheme)://\(host)\(port)")
    }
}

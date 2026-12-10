import AppKit
import CryptoKit
import Foundation

/// Signs in to an MCP server in the owner's browser: OAuth 2.1 authorization code with PKCE (S256),
/// a random state, the server as the token's resource (RFC 8707), and a loopback redirect. The app
/// registers itself when the server allows it (RFC 7591); otherwise the owner gives a client ID.
struct MCPSignIn {
    var http: OAuthHTTP = URLSessionOAuthHTTP()
    var store: MCPTokenStore = KeychainMCPTokenStore()
    var openBrowser: (URL) -> Void = { NSWorkspace.shared.open($0) }

    func signIn(to config: MCPServerConfig, challenge: String?) async throws {
        guard let server = URL(string: config.url), Endpoint.isAllowed(server) else { throw OAuthError.insecureEndpoint }
        let authServer = try await OAuthDiscovery(http: http).authorizationServer(for: server, challenge: challenge)
        let loopback = try LoopbackRedirect()
        let redirect = try await loopback.start()
        do {
            let clientID = try await clientID(for: config, at: authServer, redirect: redirect)
            let request = AuthorizationRequest(clientID: clientID, redirect: redirect, resource: config.url)
            openBrowser(request.url(at: authServer, scope: Self.requestedScope(challenge: challenge, supported: authServer.scopes)))
            let returned = try await withTaskCancellationHandler { try await loopback.callback() } onCancel: { loopback.cancel() }
            let code = try request.code(from: returned)
            let grant = OAuthGrant(accessToken: "", clientID: clientID, tokenEndpoint: authServer.tokenEndpoint, resource: config.url)
            let (response, _) = try await http.post(authServer.tokenEndpoint, form: request.tokenForm(code: code))
            try store.save(try grant.updated(with: response), for: config.id)
        } catch {
            loopback.cancel()
            throw error
        }
    }

    func signOut(of config: MCPServerConfig) throws {
        try store.remove(for: config.id)
    }

    private func clientID(for config: MCPServerConfig, at server: AuthorizationServer, redirect: URL) async throws -> String {
        if let given = config.oauthClientID, !given.isEmpty { return given }
        guard let registration = server.registrationEndpoint, Endpoint.isAllowed(registration) else { throw OAuthError.noClientID }
        let (response, _) = try await http.post(registration, json: [
            "client_name": "Finance", "redirect_uris": [.string(redirect.absoluteString)],
            "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        ])
        guard let clientID = response["client_id"]?.stringValue else { throw OAuthError.noClientID }
        return clientID
    }

    /// The 401's scope plus every scope the server supports. A 401 names the least a server needs
    /// (often only reading); asking for all lets its consent page offer the rest, which the owner
    /// can still decline there.
    static func requestedScope(challenge: String?, supported: [String]) -> String {
        var scopes = scope(in: challenge)?.split(separator: " ").map(String.init) ?? []
        for scope in supported where !scopes.contains(scope) { scopes.append(scope) }
        return scopes.joined(separator: " ")
    }

    /// The scope a 401 asked for, if it named one.
    static func scope(in challenge: String?) -> String? {
        guard let challenge, let range = challenge.range(of: "scope=\"") else { return nil }
        let rest = challenge[range.upperBound...]
        return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
    }
}

/// One sign-in attempt's secrets: the PKCE verifier and the state, used once.
struct AuthorizationRequest {
    let clientID: String
    let redirect: URL
    let resource: String
    let verifier = AuthorizationRequest.randomToken()
    let state = AuthorizationRequest.randomToken()

    var challenge: String {
        Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    func url(at server: AuthorizationServer, scope: String) -> URL {
        var parameters = [
            "response_type": "code", "client_id": clientID, "redirect_uri": redirect.absoluteString,
            "code_challenge": challenge, "code_challenge_method": "S256", "state": state, "resource": resource,
        ]
        if !scope.isEmpty { parameters["scope"] = scope }
        let separator = server.authorizationEndpoint.query == nil ? "?" : "&"
        return URL(string: server.authorizationEndpoint.absoluteString + separator + FormEncoding.encoded(parameters))
            ?? server.authorizationEndpoint
    }

    /// The code from the browser's return, after checking it answers this request.
    func code(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        if let error = value("error") { throw OAuthError.denied(value("error_description") ?? error) }
        guard value("state") == state else { throw OAuthError.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw OAuthError.denied("no code returned") }
        return code
    }

    func tokenForm(code: String) -> [String: String] {
        [
            "grant_type": "authorization_code", "code": code, "redirect_uri": redirect.absoluteString,
            "client_id": clientID, "code_verifier": verifier, "resource": resource,
        ]
    }

    static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    static func base64URL(_ bytes: Data) -> String {
        bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

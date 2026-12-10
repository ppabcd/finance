import XCTest
@testable import Finance

/// Answers sign-in requests by URL, and keeps what was posted.
final class ScriptedOAuthHTTP: OAuthHTTP {
    var answers: [String: JSONValue]
    private(set) var forms: [[String: String]] = []
    private(set) var registrations: [JSONValue] = []

    init(_ answers: [String: JSONValue]) {
        self.answers = answers
    }

    func get(_ url: URL) async throws -> (JSONValue, Int) {
        answers[url.absoluteString].map { ($0, 200) } ?? (.null, 404)
    }

    func post(_ url: URL, form: [String: String]) async throws -> (JSONValue, Int) {
        forms.append(form)
        return (answers[url.absoluteString] ?? .null, 200)
    }

    func post(_ url: URL, json: JSONValue) async throws -> (JSONValue, Int) {
        registrations.append(json)
        return (answers[url.absoluteString] ?? .null, 201)
    }
}

final class MemoryTokenStore: MCPTokenStore {
    var grants: [UUID: OAuthGrant] = [:]

    func grant(for server: UUID) throws -> OAuthGrant? { grants[server] }
    func save(_ grant: OAuthGrant, for server: UUID) throws { grants[server] = grant }
    func remove(for server: UUID) throws { grants[server] = nil }
}

final class MCPOAuthTests: XCTestCase {
    private let challenge = #"Bearer error="invalid_token", resource_metadata="https://mcp.example/.well-known/oauth-protected-resource", scope="read""#

    func testFindsTheSignInServerFromThe401() async throws {
        let http = ScriptedOAuthHTTP([
            "https://mcp.example/.well-known/oauth-protected-resource": ["authorization_servers": ["https://auth.example"]],
            "https://auth.example/.well-known/oauth-authorization-server": [
                "authorization_endpoint": "https://auth.example/authorize", "token_endpoint": "https://auth.example/token",
                "registration_endpoint": "https://auth.example/register", "scopes_supported": ["read", "write"],
            ],
        ])
        let server = try await OAuthDiscovery(http: http).authorizationServer(for: URL(string: "https://mcp.example/mcp")!, challenge: challenge)
        XCTAssertEqual(server.tokenEndpoint.absoluteString, "https://auth.example/token")
        XCTAssertEqual(server.registrationEndpoint?.absoluteString, "https://auth.example/register")
        XCTAssertEqual(MCPSignIn.scope(in: challenge), "read")
        XCTAssertEqual(MCPSignIn.requestedScope(challenge: challenge, supported: server.scopes), "read write")
        XCTAssertEqual(MCPSignIn.requestedScope(challenge: nil, supported: []), "")
    }

    func testSignInPagesMustBeHTTPS() {
        let plain: JSONValue = ["authorization_endpoint": "http://auth.example/a", "token_endpoint": "https://auth.example/t"]
        XCTAssertNil(OAuthDiscovery.authorizationServer(from: plain))
        let paths = OAuthDiscovery.metadataURLs(for: URL(string: "https://auth.example/tenant")!).map(\.absoluteString)
        XCTAssertEqual(paths.first, "https://auth.example/.well-known/oauth-authorization-server/tenant")
    }

    func testTheBrowserRequestUsesPKCEAndTheAnswerMustCarryItsState() throws {
        let request = AuthorizationRequest(clientID: "c1", redirect: URL(string: "http://127.0.0.1:5000/callback")!, resource: "https://mcp.example/mcp")
        let server = AuthorizationServer(
            authorizationEndpoint: URL(string: "https://auth.example/authorize")!, tokenEndpoint: URL(string: "https://auth.example/token")!,
            registrationEndpoint: nil, scopes: []
        )
        let query = URLComponents(url: request.url(at: server, scope: "read"), resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in query.first { $0.name == name }?.value }
        XCTAssertEqual(value("code_challenge_method"), "S256")
        XCTAssertEqual(value("code_challenge"), request.challenge)
        XCTAssertNotEqual(request.challenge, request.verifier)
        XCTAssertEqual(value("resource"), "https://mcp.example/mcp")
        XCTAssertEqual(value("redirect_uri"), "http://127.0.0.1:5000/callback")

        let good = URL(string: "http://127.0.0.1/callback?code=abc&state=\(request.state)")!
        XCTAssertEqual(try request.code(from: good), "abc")
        XCTAssertThrowsError(try request.code(from: URL(string: "http://127.0.0.1/callback?code=abc&state=forged")!)) {
            XCTAssertEqual($0 as? OAuthError, .stateMismatch)
        }
        XCTAssertThrowsError(try request.code(from: URL(string: "http://127.0.0.1/callback?error=access_denied")!))
        XCTAssertEqual(request.tokenForm(code: "abc")["code_verifier"], request.verifier)
    }

    func testAnExpiredTokenIsRefreshedAndTheRefreshTokenKept() async throws {
        let store = MemoryTokenStore()
        let server = UUID()
        store.grants[server] = OAuthGrant(
            accessToken: "old", refreshToken: "r1", expiresAt: Date().addingTimeInterval(-10),
            clientID: "c1", tokenEndpoint: URL(string: "https://auth.example/token")!, resource: "https://mcp.example/mcp"
        )
        let http = ScriptedOAuthHTTP(["https://auth.example/token": ["access_token": "new", "expires_in": 3600]])
        let token = try await MCPAccessToken(server: server, store: store, http: http).current()

        XCTAssertEqual(token, "new")
        XCTAssertEqual(store.grants[server]?.refreshToken, "r1")
        XCTAssertEqual(http.forms.first?["grant_type"], "refresh_token")
        XCTAssertEqual(http.forms.first?["resource"], "https://mcp.example/mcp")
    }

    func testTheLoopbackCatchesTheBrowsersReturn() async throws {
        let loopback = try LoopbackRedirect()
        let redirect = try await loopback.start()
        XCTAssertEqual(redirect.host(), "127.0.0.1")
        async let caught = loopback.callback()
        let browser = URL(string: redirect.absoluteString + "?code=xyz&state=s")!
        _ = try await URLSession(configuration: .ephemeral).data(from: browser)
        let returned = try await caught
        XCTAssertEqual(URLComponents(url: returned, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "xyz")
        XCTAssertNil(LoopbackRedirect.callbackURL(in: "GET /favicon.ico HTTP/1.1"))
    }

    func testFormsAreEscaped() {
        XCTAssertEqual(FormEncoding.encoded(["b": "x y&z", "a": "1"]), "a=1&b=x%20y%26z")
    }
}

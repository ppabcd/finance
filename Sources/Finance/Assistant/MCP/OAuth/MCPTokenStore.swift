import Foundation

/// What a sign-in to one MCP server gave Finance: the tokens, and what's needed to refresh them.
struct OAuthGrant: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    let clientID: String
    let tokenEndpoint: URL
    /// The MCP server's URL, sent as the RFC 8707 resource so a token only works there.
    let resource: String

    /// Refreshes a minute early, so a request doesn't start with a token about to expire.
    var isExpired: Bool {
        expiresAt.map { $0.timeIntervalSinceNow < 60 } ?? false
    }

    /// Reads a token response; keeps the old refresh token when the server doesn't send a new one.
    func updated(with response: JSONValue, now: Date = .now) throws -> OAuthGrant {
        guard let access = response["access_token"]?.stringValue else {
            let why = response["error_description"]?.stringValue ?? response["error"]?.stringValue ?? "no access_token"
            throw OAuthError.tokenRefused(why)
        }
        var grant = self
        grant.accessToken = access
        grant.refreshToken = response["refresh_token"]?.stringValue ?? refreshToken
        grant.expiresAt = response["expires_in"]?.numberValue.map { now.addingTimeInterval($0) }
        return grant
    }
}

/// Sign-in grants in the Keychain, one item per MCP server; never in the settings file.
protocol MCPTokenStore {
    func grant(for server: UUID) throws -> OAuthGrant?
    func save(_ grant: OAuthGrant, for server: UUID) throws
    func remove(for server: UUID) throws
}

struct KeychainMCPTokenStore: MCPTokenStore {
    private static let service = "id.rezajuliandri.finance.mcp-oauth"

    func grant(for server: UUID) throws -> OAuthGrant? {
        try item(for: server).load().flatMap { try? JSONDecoder().decode(OAuthGrant.self, from: $0) }
    }

    func save(_ grant: OAuthGrant, for server: UUID) throws {
        try item(for: server).save(JSONEncoder().encode(grant))
    }

    func remove(for server: UUID) throws {
        try item(for: server).delete()
    }

    private func item(for server: UUID) -> KeychainItem {
        KeychainItem(service: Self.service, account: server.uuidString)
    }
}

/// Hands the HTTP transport a current access token, refreshing it when it expired or was refused.
final class MCPAccessToken {
    private let server: UUID
    private let store: MCPTokenStore
    private let http: OAuthHTTP

    init(server: UUID, store: MCPTokenStore, http: OAuthHTTP = URLSessionOAuthHTTP()) {
        self.server = server
        self.store = store
        self.http = http
    }

    var hasGrant: Bool {
        ((try? store.grant(for: server)) ?? nil) != nil
    }

    func current() async throws -> String? {
        guard let grant = try store.grant(for: server) else { return nil }
        guard grant.isExpired else { return grant.accessToken }
        return try await refreshed(grant)
    }

    /// After a 401: one refresh, if there is a refresh token; nil when signing in again is needed.
    func refreshAfterRejection() async -> String? {
        guard let grant = try? store.grant(for: server), grant.refreshToken != nil else { return nil }
        return try? await refreshed(grant)
    }

    private func refreshed(_ grant: OAuthGrant) async throws -> String? {
        guard let refreshToken = grant.refreshToken else { return nil }
        let form = [
            "grant_type": "refresh_token", "refresh_token": refreshToken,
            "client_id": grant.clientID, "resource": grant.resource,
        ]
        let (response, _) = try await http.post(grant.tokenEndpoint, form: form)
        let renewed = try grant.updated(with: response)
        try store.save(renewed, for: server)
        return renewed.accessToken
    }
}

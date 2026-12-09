import Foundation

/// The zone the setup-only Cloudflare API token is limited to.
struct CloudflareSetupScope: Equatable {
    var domain: String
}

/// How to make the API token setup needs: the least the provisioners call, short-lived.
enum CloudflareTokenGuide {
    struct Permission {
        let scope: String
        let name: String
        let level: String

        var line: String { "\(scope) → \(name) → \(level)" }
    }

    static let tokenName = "Finance relay setup"
    static let tokensPageURL = URL(string: "https://dash.cloudflare.com/profile/api-tokens")

    static let relayPermissions = [
        Permission(scope: "Account", name: "Workers Scripts", level: "Edit"),
        Permission(scope: "Zone", name: "Email Routing Rules", level: "Edit"),
        Permission(scope: "Zone", name: "Zone", level: "Read"),
        Permission(scope: "Zone", name: "Zone Settings", level: "Read"),
    ]

    static func guide(for scope: CloudflareSetupScope) -> SetupGuide {
        SetupGuide(
            title: "How to create the token",
            steps: manualSteps(for: scope),
            agentPrompt: agentPrompt(for: scope),
            pageTitle: "Open API Tokens",
            pageURL: tokensPageURL
        )
    }

    static func manualSteps(for scope: CloudflareSetupScope) -> [String] {
        [
            "Cloudflare dashboard → My Profile → API Tokens → Create Token → Custom token.",
            "Name it “\(tokenName)”.",
            "Permissions: " + relayPermissions.map(\.line).joined(separator: "; ") + ".",
            "Account Resources: Include → your account (only that one).",
            "Zone Resources: Include → Specific zone → \(zoneLabel(scope.domain)).",
            "TTL: end tomorrow. Create the token and paste it above.",
            "Once setup succeeds you can delete this token: the app never stores it.",
        ]
    }

    /// For a browser AI agent. It stops before creating the token and never handles its value.
    static func agentPrompt(for scope: CloudflareSetupScope) -> String {
        let permissionLines = relayPermissions.enumerated()
            .map { "  \($0.offset + 1). \($0.element.line)" }
            .joined(separator: "\n")
        let zoneLine = "\n- Zone Resources: Include → Specific zone → \(zoneLabel(scope.domain))"
        return """
        Help me create a Cloudflare API token at dash.cloudflare.com (I'm already signed in).

        Go to My Profile → API Tokens → Create Token → Custom token (Get started) and fill in:
        - Token name: "\(tokenName)"
        - Permissions:
        \(permissionLines)
        - Account Resources: Include → my account (only that one)\(zoneLine)
        - TTL: ends tomorrow
        Don't add any other permission and don't choose "All zones" or "All accounts".

        Stop on the Summary page and show me the summary before pressing Create Token.
        After the token is created, do NOT read, copy or write the token value anywhere,
        including this chat. I'll copy it myself.
        """
    }

    private static func zoneLabel(_ domain: String) -> String {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? "[YOUR DOMAIN]" : trimmed
    }
}

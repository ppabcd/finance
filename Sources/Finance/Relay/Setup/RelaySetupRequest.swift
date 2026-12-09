import Foundation

enum RelaySetupError: LocalizedError {
    case missingToken
    case invalidDomain
    case invalidMailboxName
    case noSenders
    case zoneNotFound(String)
    case workerFilesMissing
    case relayNotSetUp

    var errorDescription: String? {
        switch self {
        case .missingToken: "Paste a Cloudflare API token."
        case .invalidDomain: "Enter a domain like example.com."
        case .invalidMailboxName: "Use letters, numbers, dots or dashes before the @."
        case .noSenders: "Add at least one Gmail address you'll forward receipts from."
        case .zoneNotFound(let domain): "\(domain) isn't in that Cloudflare account, or the token can't read it."
        case .workerFilesMissing: "The relay's Worker files are missing from the app. Build it with ./build.sh."
        case .relayNotSetUp: "This Mac has no relay to update. Choose Start over to set one up."
        }
    }
}

struct EmailRoutingDisabledError: LocalizedError {
    let domain: String
    let dashboardURL: URL?

    var errorDescription: String? {
        "Email Routing is off for \(domain). Turn it on in Cloudflare (Email → Email Routing), "
            + "then press Set Up again. If this domain already receives mail elsewhere, "
            + "check Cloudflare's MX warning first."
    }
}

struct RelaySetupRequest {
    private static let domainPattern = #/^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/#
    private static let mailboxPattern = #/^[a-z0-9]([a-z0-9._-]{0,62}[a-z0-9])?$/#

    var domain = ""
    var mailboxName = "transaction"
    var allowedSenders: [String] = []

    var relayAddress: String { "\(mailboxName)@\(domain)" }

    func validated() throws -> RelaySetupRequest {
        let request = try normalized()
        guard request.domain.wholeMatch(of: Self.domainPattern) != nil else { throw RelaySetupError.invalidDomain }
        guard request.mailboxName.wholeMatch(of: Self.mailboxPattern) != nil else {
            throw RelaySetupError.invalidMailboxName
        }
        guard !request.allowedSenders.isEmpty else { throw RelaySetupError.noSenders }
        return request
    }

    private func normalized() throws -> RelaySetupRequest {
        let trimmed: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return RelaySetupRequest(
            domain: trimmed(domain).lowercased(),
            mailboxName: trimmed(mailboxName).lowercased(),
            allowedSenders: try SenderList.validated(allowedSenders)
        )
    }
}

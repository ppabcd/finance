import Foundation

/// A limited Cloudflare API token (Workers Scripts: Edit, Zone: Read) the owner chose to keep so
/// the relay Worker can be brought up to date without asking. Only in this Mac's Keychain; it is
/// never shown again, and it is removed when turned off or when Cloudflare refuses it.
struct RelayUpdateToken {
    private let item = KeychainItem(service: "id.rezajuliandri.finance.relay-update-token", account: "token")

    func load() -> String? {
        guard let stored = try? item.load() else { return nil }
        return String(data: stored, encoding: .utf8)
    }

    func keep(_ token: String) throws {
        try item.save(Data(token.utf8))
    }

    func forget() {
        try? item.delete()
    }
}

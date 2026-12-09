import Foundation

/// A Cloudflare API token the owner chose to keep for a day, so repeated relay updates don't each
/// need a new one. Only in this Mac's Keychain, and gone after its day or when Cloudflare refuses it.
struct KeptCloudflareToken {
    static let lifetime: TimeInterval = 24 * 60 * 60

    private struct Stored: Codable {
        let token: String
        let expiresAt: Date
    }

    private let item = KeychainItem(service: "id.rezajuliandri.finance.cloudflare-token", account: "token")

    /// The kept token while it is still within its day; an expired one is deleted on the way.
    func load(now: Date = .now) -> (token: String, expiresAt: Date)? {
        guard let blob = try? item.load(), let stored = try? JSONDecoder().decode(Stored.self, from: blob) else { return nil }
        guard stored.expiresAt > now else {
            forget()
            return nil
        }
        return (stored.token, stored.expiresAt)
    }

    func keep(_ token: String, now: Date = .now) throws {
        try item.save(try JSONEncoder().encode(Stored(token: token, expiresAt: now.addingTimeInterval(Self.lifetime))))
    }

    func forget() {
        try? item.delete()
    }
}

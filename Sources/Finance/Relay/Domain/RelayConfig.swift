import Foundation

/// Everything this Mac needs to reach its relay. Lives only in the Keychain.
struct RelayConfig: Codable, Equatable {
    let workerURL: URL
    let deviceToken: String
    let privateKeyRaw: Data
    /// The address Gmail forwards bank receipts to, e.g. transaction@example.com.
    let relayAddress: String

    var domain: String? {
        relayAddress.split(separator: "@").last.map(String.init)
    }
}

struct RelayConfigVault {
    private let item = KeychainItem(service: "id.rezajuliandri.finance.relay", account: "config")

    func load() throws -> RelayConfig? {
        guard let encoded = try item.load() else { return nil }
        return try JSONDecoder().decode(RelayConfig.self, from: encoded)
    }

    func save(_ config: RelayConfig) throws {
        try item.save(JSONEncoder().encode(config))
    }

    func delete() throws {
        try item.delete()
    }
}

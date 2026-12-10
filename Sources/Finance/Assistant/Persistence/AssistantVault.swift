import CryptoKit
import Foundation

protocol AssistantStore {
    func loadContents() throws -> AssistantContents
    func saveContents(_ contents: AssistantContents) throws
}

/// The assistant's settings, MCP server tokens, conversation and reports, sealed with AES-256-GCM
/// under their own key in the Keychain, like the ledger.
struct AssistantVault: AssistantStore {
    private static let context = Data("finance assistant v1".utf8)

    let file: URL
    var keys: LedgerKeyStore = KeychainLedgerKeyStore(
        item: KeychainItem(service: "id.rezajuliandri.finance.assistant", account: "assistant-key")
    )

    static var standardFile: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "Finance/assistant.sealed")
    }

    func loadContents() throws -> AssistantContents {
        guard FileManager.default.fileExists(atPath: file.path) else { return AssistantContents() }
        guard let key = try keys.existingKey() else { throw TransactionVaultError.keyMissing }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        let plaintext = try AES.GCM.open(box, using: key, authenticating: Self.context)
        return try JSONDecoder().decode(AssistantContents.self, from: plaintext)
    }

    func saveContents(_ contents: AssistantContents) throws {
        let key = try keys.existingKey() ?? keys.newKey()
        let sealed = try AES.GCM.seal(JSONEncoder().encode(contents), using: key, authenticating: Self.context)
        guard let combined = sealed.combined else { throw TransactionVaultError.sealingFailed }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try combined.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// API keys, one Keychain item per entry of the priority list. Entered only in the app; never shown again.
protocol APIKeyStore {
    func key(for choice: ModelChoice) throws -> String?
    func save(_ key: String, for choice: ModelChoice) throws
    func remove(for choice: ModelChoice) throws
}

struct KeychainAPIKeyStore: APIKeyStore {
    private static let service = "id.rezajuliandri.finance.model-keys"

    func key(for choice: ModelChoice) throws -> String? {
        try item(for: choice).load().map { String(decoding: $0, as: UTF8.self) }
    }

    func save(_ key: String, for choice: ModelChoice) throws {
        try item(for: choice).save(Data(key.utf8))
    }

    func remove(for choice: ModelChoice) throws {
        try item(for: choice).delete()
    }

    private func item(for choice: ModelChoice) -> KeychainItem {
        KeychainItem(service: Self.service, account: choice.id.uuidString)
    }
}

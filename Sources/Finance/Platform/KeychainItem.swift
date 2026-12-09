import Foundation
import Security

struct KeychainError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "Keychain error \(status): \(reason)"
    }
}

/// One generic-password item in the login Keychain, holding an opaque blob.
struct KeychainItem {
    let service: String
    let account: String

    func load() throws -> Data? {
        var query = identifyingQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return result as? Data
    }

    /// Always writes a fresh item rather than updating in place: an item another process created
    /// first under this name would keep that process's access list, and our secrets with it.
    func save(_ secretBlob: Data) throws {
        try delete()
        try insert(secretBlob)
    }

    func delete() throws {
        let status = SecItemDelete(identifyingQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    private func insert(_ secretBlob: Data) throws {
        var attributes = identifyingQuery
        attributes[kSecValueData as String] = secretBlob
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private var identifyingQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

import CryptoKit
import Foundation

/// Tells whether the relay Worker in Cloudflare runs the code this app carries, so Settings
/// can offer an update. Only a hint for the owner: nothing security-relevant depends on it.
enum RelayWorkerVersion {
    private static let deployedPreference = "deployedRelayWorker"
    static let deployedNotification = Notification.Name("id.rezajuliandri.finance.relay-worker-deployed")

    static func recordDeployed(_ modules: [WorkerModule], in preferences: UserDefaults = .standard) {
        preferences.set(fingerprint(of: modules), forKey: deployedPreference)
        NotificationCenter.default.post(name: deployedNotification, object: nil)
    }

    /// True when the bundled Worker differs from the last one this Mac deployed, or none was recorded.
    static func isUpdateAvailable(in preferences: UserDefaults = .standard) -> Bool {
        guard let bundled = bundledFingerprint else { return false }
        return preferences.string(forKey: deployedPreference) != bundled
    }

    static func fingerprint(of modules: [WorkerModule]) -> String {
        var hash = SHA256()
        for module in modules {
            hash.update(data: Data(module.filename.utf8))
            hash.update(data: Data([0]))
            hash.update(data: module.source)
            hash.update(data: Data([0]))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static let bundledFingerprint: String? = (try? BundledWorker.modules()).map(fingerprint(of:))
}

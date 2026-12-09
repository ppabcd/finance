import CryptoKit
import Foundation

/// Gmail's forwarding confirmation for the relay address: the code to type into Gmail, and the
/// link that confirms it in one click. The Worker seals it only when Google itself sent it.
struct GmailConfirmation: Identifiable, Equatable {
    private static let millisecondsPerSecond = 1000.0
    private static let confirmationHosts: Set = ["mail-settings.google.com", "mail.google.com"]
    /// The Worker's own limit; a confirmation is never shown for longer, whatever the delivery says.
    private static let lifetimeMilliseconds = 10 * 60 * 1000.0

    let id: String
    let code: String?
    /// Only ever a Google mail-settings link.
    let link: URL?
    let receivedAt: Date
    let expiresAt: Date

    func isActive(at date: Date) -> Bool {
        expiresAt > date
    }

    /// Checked as strictly as the Worker does, so a tampered relay can't make the app open
    /// anything but Google's mail settings.
    static func confirmationLink(from text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme == "https",
              let host = url.host(), confirmationHosts.contains(host), url.path().hasPrefix("/mail/")
        else { return nil }
        return url
    }
}

extension GmailConfirmation {
    /// The times come from inside the sealed contents: the outer delivery isn't encrypted, so a
    /// tampered transport could otherwise keep an old confirmation listed for long.
    init(delivery: RelayDelivery, privateKey: Curve25519.KeyAgreement.PrivateKey) throws {
        let plaintext = try RelayEnvelope.open(delivery.envelope, as: .confirmation, with: privateKey)
        guard let sealed = try? JSONDecoder().decode(SealedConfirmation.self, from: plaintext) else {
            throw RelayError.malformedDelivery
        }
        let mail = MailMessage(raw: sealed.raw)
        let expiresAt = min(delivery.expiresAt, sealed.receivedAt + Self.lifetimeMilliseconds)
        self.init(
            id: delivery.id,
            code: CodeExtractor.code(in: mail),
            link: Self.confirmationLink(from: CodeExtractor.gmailConfirmationLink(in: mail)),
            receivedAt: Date(timeIntervalSince1970: sealed.receivedAt / Self.millisecondsPerSecond),
            expiresAt: Date(timeIntervalSince1970: expiresAt / Self.millisecondsPerSecond)
        )
    }
}

/// What the Worker seals for a confirmation: the email itself, as latin1 text (one character per byte).
private struct SealedConfirmation: Decodable {
    let raw: String
    let receivedAt: Double
}

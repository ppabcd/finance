import Compression
import CryptoKit
import XCTest
@testable import Finance

/// The envelopes below were sealed by worker/src/seal.js (WebCrypto in Node) with a throwaway key.
/// If either side changes its format, these interop tests are what catch it.
final class RelayEnvelopeTests: XCTestCase {
    static let privateKeyBase64 = "ANeqKQRdSl6jzy8df/yeDR8b1OEYGIiSa85M/NmQv0A="

    /// Gmail's forwarding confirmation with made-up addresses, sealed whole.
    static let workerSealedConfirmation = """
    {"id":"d4","kind":"confirmation","receivedAt":1765000000000,"expiresAt":1765000600000,"envelope":{"v":1,
    "epk":"A8YBN085UQbNbsc1Qj+czuVHKtC/WGxkg4orkt2gTUA=","nonce":"S29QMS6rUAwKSh4P",
    "ct":"ur1qxzJLqbtt8BuXItM2gkfdRE3Y+DzMYfxalKZqh4K1yPlKQ+x7cXPHk3nbUIxvRR9zUAZyLrmJSoucg6FXkD8KNfnWabyDdLOr8VcRzYnQYoiZIMjL7iI2WiTKFPguf+AYJM2DcrVjisHmDd20Ui07Ab00rX1ZiVzCFnPIXLnGQrLoCU1fDM10xhLURxXqoUuaw4C5xJbWoVuOyPAiWkgUP5VE00iAVtuUSjfzwr1YyHPP7KHgpVx2rUJdMhQ5PzDr2naZsmWgujNFA30pDN/mum6XOTrvAq7jOyEuuV7KxDrQIBvndK1cpHq79tqOoM0XCeprp1UD69oNkAguP4xkQvnzDE65EEa7TQJWDGSksULmh69zBq2zpn1/jNOTqNXwONTkgcMye15p0Vnkgp0ieIAtkMNXOyfYZKtvtMt4+bBeAWQs9WuQlybfgG4Ymu5A0jzHF+Q3D+vtMy9HdDs="}}
    """

    static func recipientKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: XCTUnwrap(Data(base64Encoded: privateKeyBase64)))
    }

    func testReadsTheCodeAndLinkOfAConfirmationTheWorkerSealed() throws {
        let confirmation = try GmailConfirmation(delivery: delivery(Self.workerSealedConfirmation), privateKey: Self.recipientKey())
        XCTAssertEqual(confirmation.code, "857120394")
        XCTAssertEqual(confirmation.link?.host(), "mail-settings.google.com")
        XCTAssertEqual(confirmation.expiresAt, Date(timeIntervalSince1970: 1_765_000_600))
    }

    func testOuterTimesCannotKeepAConfirmationListedLonger() throws {
        let stretched = Self.workerSealedConfirmation
            .replacingOccurrences(of: "\"expiresAt\":1765000600000", with: "\"expiresAt\":9765000600000")
        let confirmation = try GmailConfirmation(delivery: delivery(stretched), privateKey: Self.recipientKey())
        XCTAssertEqual(confirmation.expiresAt, Date(timeIntervalSince1970: 1_765_000_600))
    }

    func testAConfirmationCannotBeOpenedAsAReceipt() throws {
        let envelope = try delivery(Self.workerSealedConfirmation).envelope
        XCTAssertThrowsError(try TransactionCipher.open(envelope, with: Self.recipientKey())) {
            XCTAssertEqual($0 as? RelayError, .unreadableDelivery)
        }
    }

    func testAnotherMacCannotOpenIt() throws {
        let envelope = try delivery(Self.workerSealedConfirmation).envelope
        XCTAssertThrowsError(try RelayEnvelope.open(envelope, as: .confirmation, with: Curve25519.KeyAgreement.PrivateKey())) {
            XCTAssertEqual($0 as? RelayError, .unreadableDelivery)
        }
    }

    /// 256 KB of control bytes, each written by the Worker's JSON as `\u0001`: the worst a full-size email can inflate to.
    func testInflatesAWorstCaseFullSizeEmail() throws {
        let worstCase = Data(repeating: 0x5C, count: 256 * 1024 * 6 + 64)
        var deflated = Data(count: worstCase.count)
        let written = deflated.withUnsafeMutableBytes { target in
            worstCase.withUnsafeBytes { source in
                compression_encode_buffer(
                    target.bindMemory(to: UInt8.self).baseAddress!, worstCase.count,
                    source.bindMemory(to: UInt8.self).baseAddress!, worstCase.count, nil, COMPRESSION_ZLIB
                )
            }
        }
        XCTAssertEqual(try RelayEnvelope.inflate(deflated.prefix(written)).count, worstCase.count)
    }

    func testInflateRefusesGarbage() {
        XCTAssertThrowsError(try RelayEnvelope.inflate(Data()))
        XCTAssertThrowsError(try RelayEnvelope.inflate(Data([0xFF, 0xFF, 0xFF])))
    }

    private func delivery(_ json: String) throws -> RelayDelivery {
        try JSONDecoder().decode(RelayDelivery.self, from: Data(json.utf8))
    }
}

final class ConfirmationLinkTests: XCTestCase {
    func testOnlyGoogleMailSettingsLinksAreKept() {
        XCTAssertNotNil(GmailConfirmation.confirmationLink(from: "https://mail-settings.google.com/mail/vf-abc"))
        XCTAssertNotNil(GmailConfirmation.confirmationLink(from: "https://mail.google.com/mail/vf-abc"))
        XCTAssertNil(GmailConfirmation.confirmationLink(from: "http://mail-settings.google.com/mail/vf-abc"))
        XCTAssertNil(GmailConfirmation.confirmationLink(from: "https://mail.google.com/a/other"))
        XCTAssertNil(GmailConfirmation.confirmationLink(from: "https://mail-settings.google.com.evil.test/mail/x"))
        XCTAssertNil(GmailConfirmation.confirmationLink(from: "https://evil.test/?u=https://mail.google.com"))
        XCTAssertNil(GmailConfirmation.confirmationLink(from: nil))
    }
}

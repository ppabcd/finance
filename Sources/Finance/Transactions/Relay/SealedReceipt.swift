import CryptoKit
import Foundation

/// What the relay Worker seals for a bank receipt (worker/src/transactions.js): the headers the app
/// shows, the sender it verified, and the email reduced to its visible text, or the raw email when
/// the Worker couldn't reduce it.
struct SealedReceipt: Codable, Equatable {
    let from: String
    let domain: String
    let subject: String
    let date: String
    var nodes: [ReceiptTextNode]?
    var raw: String?
    var truncated: Bool?
    var receivedAt: Double?
}

/// One visible piece of text, with the table cell it sits in when it is in one.
struct ReceiptTextNode: Codable, Equatable {
    let text: String
    var row: Int?
    var column: Int?
    /// How many cells the node's row has.
    var columns: Int?

    private enum CodingKeys: String, CodingKey {
        case text = "t"
        case row
        case column = "col"
        case columns = "cols"
    }
}

/// Opens envelopes the Worker sealed as receipts.
enum TransactionCipher {
    static func open(_ envelope: SealedEnvelope, with privateKey: Curve25519.KeyAgreement.PrivateKey) throws -> SealedReceipt {
        let plaintext = try RelayEnvelope.open(envelope, as: .receipt, with: privateKey)
        guard let receipt = try? JSONDecoder().decode(SealedReceipt.self, from: plaintext) else {
            throw RelayError.malformedDelivery
        }
        return receipt
    }
}

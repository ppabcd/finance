import Foundation

/// One money movement read from a bank or e-wallet receipt.
struct Transaction: Codable, Equatable {
    enum Kind: String, Codable {
        case expense
        case income
        case transferOut = "transfer-out"
        case refund
    }

    let kind: Kind
    let amount: Money
    let occurredAt: Date
    var counterparty: String?
    /// The owner's own card or account, as its last four digits.
    var instrument: String?
    var reference: String?
    var channel: String?
    /// Everything else the reader found, by the field name its template uses (fee, total, ...).
    var extras: [String: TransactionValue] = [:]
    /// Which extractor produced this, e.g. "id.blu/qris".
    let source: String
    /// Set when the reading is uncertain: a guessed reading, or an email that arrived cut short.
    var needsReview = false
}

struct Money: Codable, Equatable {
    let amount: Decimal
    let currency: String
}

enum TransactionValue: Codable, Equatable {
    case text(String)
    case money(Money)
    case date(Date)
}

extension Transaction {
    /// Readings the assistant made start their source with this.
    static let assistantSourcePrefix = "assistant/"

    var isAssistantReading: Bool {
        source.hasPrefix(Self.assistantSourcePrefix)
    }
}

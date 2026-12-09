import Foundation

/// A receipt whose sender the relay Worker has checked: listed for transactions, and passing DMARC
/// or aligned DKIM for `domain` when Gmail received it. Only made from a sealed receipt, which only
/// that Worker can produce for this Mac's key, so extractors can trust `from` and `domain`.
struct VerifiedEmail {
    let from: String
    let domain: String
    let subject: String
    /// The Date header as written (RFC 2822), for receipts without a time in their text.
    let dateHeader: String
    let receivedAt: Date
    let nodes: [ReceiptTextNode]
    /// False when the Worker sent the raw email or cut it short: readings from it need a look.
    let isComplete: Bool

    init(receipt: SealedReceipt) {
        from = receipt.from.lowercased()
        domain = receipt.domain.lowercased()
        subject = receipt.subject
        dateHeader = receipt.date
        receivedAt = Date(timeIntervalSince1970: (receipt.receivedAt ?? 0) / 1000)
        nodes = receipt.nodes ?? Self.lineNodes(fromRaw: receipt.raw ?? "")
        isComplete = receipt.nodes != nil && receipt.truncated != true
    }

    /// The raw fallback has no table positions: one node per line of its readable text.
    private static func lineNodes(fromRaw raw: String) -> [ReceiptTextNode] {
        let mail = MailMessage(raw: raw)
        let text = mail.htmlSource.isEmpty ? mail.plainText : mail.htmlText()
        return text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { ReceiptTextNode(text: $0) }
    }
}

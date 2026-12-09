import Foundation

/// Why an entry counts (or doesn't) as money moved between the owner's own accounts, which is
/// neither spending nor income.
enum OwnTransferMarking: String, Codable {
    /// The owner marked this one.
    case marked
    /// Its counterparty is one of the owner's remembered accounts.
    case byAccount = "by-account"
    /// The owner said it isn't, even if a remembered account matches.
    case notOwn = "not-own"
}

/// One of the owner's own accounts at another bank, as the receipts name it: the holder's name,
/// the account's last four digits, or both.
struct OwnAccount: Codable, Hashable {
    var name: String?
    var account: String?
    /// Only shown, never matched on: banks write their own names in many ways.
    var bank: String?

    init?(of entry: LedgerEntry) {
        guard let transaction = entry.transaction else { return nil }
        let name = transaction.counterparty.map(Self.normalized).flatMap { $0.isEmpty ? nil : $0 }
        let account = transaction.counterpartyAccount
        guard name != nil || account != nil else { return nil }
        self.name = name
        self.account = account
        self.bank = entry.ownTransferBank
    }

    /// Transfers either way; a purchase at a shop with the same name isn't one.
    func matches(_ transaction: Transaction) -> Bool {
        guard transaction.kind == .transferOut || transaction.kind == .income else { return false }
        if let account, transaction.counterpartyAccount != account { return false }
        if let name, transaction.counterparty.map(Self.normalized) != name { return false }
        return true
    }

    var label: String {
        [bank, name, account.map { "•••• \($0)" }].compactMap { $0 }.joined(separator: " ")
    }

    private static func normalized(_ name: String) -> String {
        name.uppercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension Transaction {
    /// The other side's account, as its last four digits, when the template reads it.
    var counterpartyAccount: String? {
        guard case .text(let digits)? = extras["counterpartyAccount"] else { return nil }
        return digits
    }

    /// The other side's bank, as the receipt names it.
    var counterpartyBank: String? {
        guard case .text(let bank)? = extras["counterpartyBank"], !bank.isEmpty else { return nil }
        return bank
    }
}

extension LedgerEntry {
    var isOwnTransfer: Bool {
        marking == .marked || marking == .byAccount
    }

    /// The owner's choice first, then what the receipt says.
    var ownTransferBank: String? {
        ownBank ?? transaction?.counterpartyBank
    }

    /// Applies the remembered accounts; the owner's own choice for this entry always wins.
    func applying(_ ownAccounts: [OwnAccount]) -> LedgerEntry {
        guard marking != .marked, marking != .notOwn else { return self }
        var updated = self
        let match = transaction.flatMap { transaction in ownAccounts.first { $0.matches(transaction) } }
        updated.marking = match == nil ? nil : .byAccount
        updated.ownBank = match?.bank
        return updated
    }
}

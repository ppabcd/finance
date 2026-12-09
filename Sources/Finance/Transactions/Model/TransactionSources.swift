import Foundation

/// A bank the app can read receipts from, as its templates describe it.
struct ReceiptSource: Identifiable, Equatable {
    let id: String
    let name: String
    let country: String
    let senders: [String]
}

/// The banks to choose from, and what choosing some of them means for Gmail and the relay.
enum TransactionSources {
    static func available(from templates: [TransactionTemplate]) -> [ReceiptSource] {
        let byBank = Dictionary(grouping: templates) { "\($0.bank.country.lowercased())/\($0.bank.id)" }
        return byBank.compactMap { id, bankTemplates in
            guard let first = bankTemplates.first else { return nil }
            let senders = Set(bankTemplates.flatMap { $0.match.from.map { $0.lowercased() } })
            return ReceiptSource(id: id, name: first.bank.name, country: first.bank.country, senders: senders.sorted())
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The sources whose every sender is on the relay's transaction list.
    static func chosen(_ sources: [ReceiptSource], relayList: [String]) -> Set<String> {
        let listed = Set(relayList.map { $0.lowercased() })
        return Set(sources.filter { !$0.senders.isEmpty && $0.senders.allSatisfy(listed.contains) }.map(\.id))
    }

    static func senders(of sources: [ReceiptSource], chosen: Set<String>) -> [String] {
        Array(Set(sources.filter { chosen.contains($0.id) }.flatMap(\.senders))).sorted()
    }

    /// Forwards exactly the chosen banks' receipt senders to the transaction address.
    static func gmailFilter(senders: [String], address: String) -> GmailForwardingFilter {
        GmailForwardingFilter(
            title: "Finance bank receipts",
            id: "finance-bank-receipts",
            query: "from:(\(senders.joined(separator: " OR ")))",
            address: address
        )
    }
}

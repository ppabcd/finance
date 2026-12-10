import Foundation

/// Which bank or e-wallet a recorded receipt came from, by the template that read it, or else by
/// the domain that sent it (receipts the assistant read, or none could read yet).
enum BankNames {
    private static let byTemplate: [String: String] = names(
        in: TemplateLibrary.bundledFolder.map(TemplateLibrary.templates(in:)) ?? []
    )

    static func names(in templates: [TransactionTemplate]) -> [String: String] {
        Dictionary(templates.map { ($0.id, $0.bank.name) }, uniquingKeysWith: { first, _ in first })
    }

    static func name(of entry: LedgerEntry, templates: [String: String] = byTemplate) -> String {
        let template = entry.transaction?.source.split(separator: "/").first.map(String.init)
        return template.flatMap { templates[$0] } ?? entry.receipt.domain
    }
}

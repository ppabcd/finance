import Foundation

/// A receipt's text nodes as a template sees them: values by label, and the lines of the
/// "from -> to" party table. Labels match whole node texts exactly, so "Total" never matches
/// "Total Bayar" and a label can't be faked by a merchant name that merely contains it.
struct ReceiptText {
    /// A "following" value takes at most this many nodes ("-", "Rp", "2.500", ",00" is the longest
    /// seen), so a label the template doesn't know can't pull the rest of the receipt into a value.
    private static let maximumValueNodes = 4

    let nodes: [ReceiptTextNode]
    let layout: ReceiptLayout
    let knownLabels: Set<String>
    /// The email's Date header, as the Worker passed it on.
    let dateHeader: String

    init(email: VerifiedEmail, layout: ReceiptLayout, fieldLabels: Set<String>) {
        let stops = Set(layout.stopAt ?? [])
        nodes = Array(email.nodes.prefix { !stops.contains($0.text) })
        self.layout = layout
        knownLabels = fieldLabels.union(layout.labels ?? [])
        dateHeader = email.dateHeader
    }

    func contains(label: String) -> Bool {
        nodes.contains { $0.text == label }
    }

    /// The value after the first node whose text is `label`, or nil when there is none or it's empty.
    func value(forLabel label: String) -> String? {
        valueLines(forLabel: label).map { $0.joined(separator: " ") }
    }

    /// The nodes of that value, one per line, such as a name above an account number.
    func valueLines(forLabel label: String) -> [String]? {
        guard let index = nodes.firstIndex(where: { $0.text == label }) else { return nil }
        return valueLines(at: index)
    }

    /// The first label matching `pattern`, with its value.
    func value(forLabelMatching pattern: NSRegularExpression) -> (label: String, value: String)? {
        for (index, node) in nodes.enumerated() where pattern.firstMatch(in: node.text, range: node.fullRange) != nil {
            guard let lines = valueLines(at: index) else { continue }
            return (node.text, lines.joined(separator: " "))
        }
        return nil
    }

    /// The lines of one side of the party table, top to bottom.
    func partyLines(_ side: FieldRule.PartySide) -> [String] {
        guard let table = layout.parties,
              let row = nodes.first(where: { $0.columns == table.columns })?.row else { return [] }
        let column = side == .from ? table.fromColumn : table.toColumn
        return nodes.filter { $0.row == row && $0.column == column }.map(\.text)
    }

    private func valueLines(at labelIndex: Int) -> [String]? {
        let parts = layout.values == .sameRow ? sameRowValue(at: labelIndex) : followingValue(at: labelIndex)
        let lines = parts.filter { $0 != ":" }
        return lines.isEmpty ? nil : lines
    }

    /// Nodes after the label up to the next known label, all in the first value node's table row
    /// (so the party table that may follow a headline amount isn't read as part of it).
    private func followingValue(at labelIndex: Int) -> [String] {
        let rest = nodes[(labelIndex + 1)...]
        guard let firstRow = rest.first.map(\.row) else { return [] }
        return rest
            .prefix { !knownLabels.contains($0.text) && $0.row == firstRow }
            .prefix(Self.maximumValueNodes)
            .map(\.text)
    }

    private func sameRowValue(at labelIndex: Int) -> [String] {
        let label = nodes[labelIndex]
        guard let row = label.row, let columns = label.columns, columns > 1 else { return [] }
        return nodes.filter { $0.row == row && $0.column == columns - 1 }.map(\.text)
    }
}

private extension ReceiptTextNode {
    var fullRange: NSRange { NSRange(text.startIndex..., in: text) }
}

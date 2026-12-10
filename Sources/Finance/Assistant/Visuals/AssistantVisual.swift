import Foundation

/// Something the assistant draws in the conversation instead of writing it out: a table, a chart or
/// a row of figures. Built from a display tool's arguments, within limits, and kept with the chat.
enum AssistantVisual: Codable, Equatable {
    case table(TableVisual)
    case chart(ChartVisual)
    case stats(StatsVisual)

    /// Good or bad for the owner, drawn green or red; nil is plain.
    enum Tone: String, Codable, CaseIterable {
        case positive
        case negative
        case neutral
    }

    var title: String {
        switch self {
        case .table(let table): table.title
        case .chart(let chart): chart.title
        case .stats(let stats): stats.title
        }
    }
}

struct TableVisual: Codable, Equatable {
    static let maxColumns = 12
    static let maxRows = 300

    let title: String
    let columns: [String]
    let rows: [[String]]

    /// Rows are padded or cut to the column count, so every row lines up.
    init(title: String, columns: [String], rows: [[String]]) throws {
        guard !columns.isEmpty else { throw VisualError.empty("columns") }
        let shown = Array(columns.prefix(Self.maxColumns))
        self.title = title
        self.columns = shown
        self.rows = rows.prefix(Self.maxRows).map { row in
            Array(row.prefix(shown.count)) + Array(repeating: "", count: max(0, shown.count - row.count))
        }
    }

    /// A signed amount's colour: "+…" green, "-…" or "(…)" red, anything else plain.
    static func tone(of cell: String) -> AssistantVisual.Tone? {
        let trimmed = cell.trimmingCharacters(in: .whitespaces)
        guard let value = VisualNumber.value(of: trimmed), value != 0 else { return nil }
        if value < 0 { return .negative }
        return trimmed.hasPrefix("+") ? .positive : nil
    }

    /// Whether a column holds numbers (amounts, counts), so it is right-aligned and sorts by value.
    func isNumeric(column: Int) -> Bool {
        let values = rows.map { $0[column] }.filter { !$0.isEmpty }
        return !values.isEmpty && values.allSatisfy { VisualNumber.value(of: $0) != nil }
    }

    var csv: String {
        ([columns] + rows).map { row in
            row.map { cell in
                cell.contains(where: { ",\"\n".contains($0) }) ? "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : cell
            }.joined(separator: ",")
        }.joined(separator: "\n")
    }
}

struct ChartVisual: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case bar
        case line
        case donut
    }

    struct Point: Codable, Equatable {
        let label: String
        let value: Double
        /// Points sharing a series are drawn together (one line, one bar colour); nil for a single series.
        var series: String?
        var tone: AssistantVisual.Tone?
    }

    static let maxPoints = 120

    let title: String
    let kind: Kind
    let points: [Point]
    /// Shown on the value axis, e.g. "IDR".
    var unit: String?

    init(title: String, kind: Kind, points: [Point], unit: String?) throws {
        guard !points.isEmpty else { throw VisualError.empty("points") }
        self.title = title
        self.kind = kind
        self.points = Array(points.prefix(Self.maxPoints))
        self.unit = unit
    }
}

struct StatsVisual: Codable, Equatable {
    struct Figure: Codable, Equatable {
        let label: String
        let value: String
        var note: String?
        /// "up", "down" or nil: drawn as an arrow.
        var trend: String?
        /// Whether this figure is good or bad news, which colours it.
        var tone: AssistantVisual.Tone?
    }

    static let maxFigures = 8

    let title: String
    let figures: [Figure]

    init(title: String, figures: [Figure]) throws {
        guard !figures.isEmpty else { throw VisualError.empty("figures") }
        self.title = title
        self.figures = Array(figures.prefix(Self.maxFigures))
    }
}

enum VisualError: LocalizedError, Equatable {
    case empty(String)
    case missing(String)

    var errorDescription: String? {
        switch self {
        case .empty(let field): "\(field) is empty: nothing to show."
        case .missing(let field): "\(field) is missing."
        }
    }
}

/// Reads an amount written in any common format as a number, for sorting and alignment:
/// "Rp1.250.000", "$1,250.50", "€1.234,56", "1 234,56 €", "CHF 1'234.50", "(1,250)", "-12,5%".
enum VisualNumber {
    static func value(of text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        let isBracketed = cleaned.hasPrefix("(") && cleaned.hasSuffix(")")
        if isBracketed { cleaned = String(cleaned.dropFirst().dropLast()) }
        cleaned = cleaned.replacingOccurrences(of: "−", with: "-")
        // A currency code or symbol at either end, and spaces or apostrophes used as grouping
        cleaned = withoutCurrency(cleaned)
        let isNegative = isBracketed || cleaned.hasPrefix("-")
        cleaned = withoutCurrency(String(cleaned.drop { $0 == "-" || $0 == "+" }))
        cleaned = cleaned.filter { !$0.isWhitespace && $0 != "'" && $0 != "’" && $0 != "%" }
        guard !cleaned.isEmpty, cleaned.allSatisfy({ "0123456789.,".contains($0) }), cleaned.contains(where: \.isNumber),
              let number = Double(normalized(cleaned)) else { return nil }
        return isNegative ? -number : number
    }

    /// Only currency codes ("IDR", "CHF"), "Rp" and currency symbols come off; other words ("3 Des")
    /// mean the text isn't an amount.
    private static let currency = try? NSRegularExpression(pattern: #"^(?:[A-Z]{3}|Rp|R\$|\p{Sc})\s*|\s*(?:[A-Z]{3}|\p{Sc})$"#)

    private static func withoutCurrency(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return currency?.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces) ?? text
    }

    /// "1.250.000,5" and "1,250,000.5" both become "1250000.5". With one kind of separator followed by
    /// exactly three digits ("1.250", "1,250") it is read as grouping, as most amounts are whole.
    private static func normalized(_ text: String) -> String {
        let lastDot = text.lastIndex(of: "."), lastComma = text.lastIndex(of: ",")
        let commaIsDecimal: Bool = switch (lastDot, lastComma) {
        case let (dot?, comma?): comma > dot
        case (nil, let comma?): text.filter { $0 == "," }.count == 1 && text[comma...].count != 4
        case (let dot?, nil): text.filter { $0 == "." }.count > 1 || text[dot...].count == 4
        default: false
        }
        let grouping: Character = commaIsDecimal ? "." : ","
        let stripped = text.filter { $0 != grouping }
        return commaIsDecimal ? stripped.replacingOccurrences(of: ",", with: ".") : stripped
    }
}

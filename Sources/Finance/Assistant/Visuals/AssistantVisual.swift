import Foundation

/// Something the assistant draws in the conversation instead of writing it out: a table, a chart or
/// a row of figures. Built from a display tool's arguments, within limits, and kept with the chat.
enum AssistantVisual: Codable, Equatable {
    case table(TableVisual)
    case chart(ChartVisual)
    case stats(StatsVisual)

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
        /// "up", "down" or nil: drawn as an arrow, green or red by the figure's own sense.
        var trend: String?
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

/// Reads "Rp1.250.000", "1,250,000.50", "-12.5%" or "42" as a number, for sorting and alignment.
enum VisualNumber {
    static func value(of text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        for prefix in ["Rp", "IDR", "USD", "$", "+"] where cleaned.hasPrefix(prefix) {
            cleaned = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        cleaned = cleaned.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "%", with: "")
        guard !cleaned.isEmpty, cleaned.allSatisfy({ "0123456789.,-".contains($0) }) else { return nil }
        return Double(normalized(cleaned))
    }

    /// "1.250.000,5" (Indonesian) and "1,250,000.5" (English) both become "1250000.5".
    private static func normalized(_ text: String) -> String {
        let lastDot = text.lastIndex(of: "."), lastComma = text.lastIndex(of: ",")
        let decimalIsComma: Bool = switch (lastDot, lastComma) {
        case let (dot?, comma?): comma > dot
        case (nil, let comma?): text[comma...].count != 4
        case (let dot?, nil): text.filter { $0 == "." }.count > 1 || text[dot...].count == 4
        default: false
        }
        let grouping: Character = decimalIsComma ? "." : ","
        let stripped = text.filter { $0 != grouping }
        return decimalIsComma ? stripped.replacingOccurrences(of: ",", with: ".") : stripped
    }
}

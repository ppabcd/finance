import Foundation

/// Tools that draw in the conversation: a table (opens in its own window), a chart, or a row of
/// figures. They only show what the model passes and touch no data, so they never ask first.
@MainActor
final class DisplayTools: ToolSource {
    static let origin = "Display"
    private let show: (AssistantVisual) -> Void

    init(show: @escaping (AssistantVisual) -> Void) {
        self.show = show
    }

    var definitions: [ToolDefinition] { [
        Self.tool("show_table", "Draws a table in the chat (the owner can open it in a window, sort it and copy "
                  + "it). Use it for any list of rows: transactions, categories, comparisons. Write amounts as "
                  + "the owner reads them, e.g. Rp1.250.000.", schema: Self.object([
            "title": ["type": "string"],
            "columns": ["type": "array", "items": ["type": "string"]],
            "rows": ["type": "array", "items": ["type": "array", "items": ["type": "string"]],
                     "description": "One array of cell texts per row, in column order"],
        ], required: ["title", "columns", "rows"])),
        Self.tool("show_chart", "Draws a chart in the chat: bar to compare amounts, line for change over time, "
                  + "donut for shares of a whole. Give plain numbers as values.", schema: Self.object([
            "title": ["type": "string"],
            "kind": ["type": "string", "enum": .array(ChartVisual.Kind.allCases.map { .string($0.rawValue) })],
            "points": ["type": "array", "items": ["type": "object", "properties": [
                "label": ["type": "string"], "value": ["type": "number"],
                "series": ["type": "string", "description": "Only when comparing several series"],
                "tone": ["type": "string", "enum": .array(AssistantVisual.Tone.allCases.map { .string($0.rawValue) }), "description": "positive = good for the owner (income, saving), drawn green; negative = bad (spending, fees, a rise in spending), drawn red"],
            ], "required": ["label", "value"]]],
            "unit": ["type": "string", "description": "e.g. IDR"],
        ], required: ["title", "kind", "points"])),
        Self.tool("show_figures", "Draws a row of headline figures, e.g. spent, received and the difference.",
                  schema: Self.object([
            "title": ["type": "string"],
            "figures": ["type": "array", "items": ["type": "object", "properties": [
                "label": ["type": "string"], "value": ["type": "string"],
                "note": ["type": "string", "description": "e.g. vs last month"],
                "trend": ["type": "string", "enum": ["up", "down"]],
                "tone": ["type": "string", "enum": .array(AssistantVisual.Tone.allCases.map { .string($0.rawValue) }), "description": "positive = good for the owner (income, saving), drawn green; negative = bad (spending, fees, a rise in spending), drawn red"],
            ], "required": ["label", "value"]]],
        ], required: ["title", "figures"])),
    ] }

    func call(_ tool: ToolDefinition, arguments: JSONValue) async -> ToolResult {
        do {
            let visual = try Self.visual(named: tool.name, from: arguments)
            show(visual)
            return ToolResult(text: "Shown to the owner. Don't repeat its contents in your reply.", isError: false)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    static func visual(named name: String, from arguments: JSONValue) throws -> AssistantVisual {
        let title = arguments["title"]?.stringValue ?? ""
        switch name {
        case "show_table":
            let rows = (arguments["rows"]?.arrayValue ?? []).map { ($0.arrayValue ?? []).map(Self.text) }
            return .table(try TableVisual(title: title, columns: (arguments["columns"]?.arrayValue ?? []).map(Self.text), rows: rows))
        case "show_chart":
            guard let kind = arguments["kind"]?.stringValue.flatMap(ChartVisual.Kind.init(rawValue:)) else { throw VisualError.missing("kind") }
            let points = (arguments["points"]?.arrayValue ?? []).compactMap(Self.point)
            return .chart(try ChartVisual(title: title, kind: kind, points: points, unit: arguments["unit"]?.stringValue))
        default:
            let figures = (arguments["figures"]?.arrayValue ?? []).map { figure in
                StatsVisual.Figure(label: Self.text(figure["label"] ?? ""), value: Self.text(figure["value"] ?? ""),
                                   note: figure["note"]?.stringValue, trend: figure["trend"]?.stringValue,
                                   tone: figure["tone"]?.stringValue.flatMap(AssistantVisual.Tone.init(rawValue:)))
            }
            return .stats(try StatsVisual(title: title, figures: figures))
        }
    }

    private static func point(_ value: JSONValue) -> ChartVisual.Point? {
        let number = value["value"]?.numberValue ?? value["value"]?.stringValue.flatMap(VisualNumber.value(of:))
        guard let number else { return nil }
        return ChartVisual.Point(
            label: text(value["label"] ?? ""), value: number, series: value["series"]?.stringValue,
            tone: value["tone"]?.stringValue.flatMap(AssistantVisual.Tone.init(rawValue:))
        )
    }

    /// A cell as text, whether the model sent a string or a number.
    private static func text(_ value: JSONValue) -> String {
        if let string = value.stringValue { return string }
        if let number = value.numberValue { return number == number.rounded() ? String(Int(number)) : String(number) }
        return value == .null ? "" : value.encodedText
    }

    private static func tool(_ name: String, _ description: String, schema: JSONValue) -> ToolDefinition {
        ToolDefinition(name: name, description: description, inputSchema: schema, isReadOnly: true, origin: origin, originalName: name)
    }

    private static func object(_ properties: [String: JSONValue], required: [JSONValue]) -> JSONValue {
        ["type": "object", "properties": .object(properties), "required": .array(required)]
    }
}

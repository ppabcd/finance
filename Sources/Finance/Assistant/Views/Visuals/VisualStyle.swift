import SwiftUI

/// The colours and symbols visuals share: green for good news, red for bad, an icon per kind.
enum VisualStyle {
    static func color(for tone: AssistantVisual.Tone?) -> Color {
        switch tone {
        case .positive: .green
        case .negative: .red
        case .neutral, nil: .primary
        }
    }

    /// A tile's fill: a light wash of its tone, or the plain card colour.
    static func fill(for tone: AssistantVisual.Tone?) -> Color {
        switch tone {
        case .positive: .green.opacity(0.12)
        case .negative: .red.opacity(0.12)
        case .neutral, nil: .secondary.opacity(0.08)
        }
    }

    static func symbol(for visual: AssistantVisual) -> String {
        switch visual {
        case .table: "tablecells"
        case .chart(let chart): chart.kind == .donut ? "chart.pie.fill" : chart.kind == .line ? "chart.xyaxis.line" : "chart.bar.fill"
        case .stats: "number.square.fill"
        }
    }

    static func tint(for visual: AssistantVisual) -> Color {
        switch visual {
        case .table: .blue
        case .chart: .purple
        case .stats: .orange
        }
    }
}

import Charts
import SwiftUI

/// A bar, line or donut chart. Several series get a colour each and a legend.
struct ChartVisualView: View {
    let chart: ChartVisual

    var body: some View {
        Chart(Array(chart.points.enumerated()), id: \.offset) { _, point in
            mark(for: point)
        }
        .chartYAxisLabel(chart.kind == .donut ? "" : chart.unit ?? "")
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel { Text(value.as(Double.self).map { Self.compact($0) } ?? "") }
            }
        }
        .chartLegend(hasSeries || chart.kind == .donut ? .visible : .hidden)
    }

    /// 4000000 as "4M" (or "4 jt", "4 Mio." in the owner's language): short enough for an axis.
    static func compact(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.notation(.compactName).locale(locale))
    }

    /// One series: green or red where the model gave a tone, the accent colour otherwise.
    private func barColor(for point: ChartVisual.Point) -> Color {
        switch point.tone {
        case .positive: .green
        case .negative: .red
        case .neutral, nil: .accentColor
        }
    }

    private var hasSeries: Bool {
        chart.points.contains { $0.series != nil }
    }

    @ChartContentBuilder private func mark(for point: ChartVisual.Point) -> some ChartContent {
        switch chart.kind {
        case .bar where !hasSeries:
            BarMark(x: .value("Label", point.label), y: .value(chart.unit ?? "Value", point.value))
                .foregroundStyle(barColor(for: point).gradient)
                .cornerRadius(4)
        case .bar:
            BarMark(x: .value("Label", point.label), y: .value(chart.unit ?? "Value", point.value))
                .foregroundStyle(by: .value("Series", point.series ?? chart.title))
                .position(by: .value("Series", point.series ?? ""))
                .cornerRadius(4)
        case .line:
            LineMark(x: .value("Label", point.label), y: .value(chart.unit ?? "Value", point.value))
                .foregroundStyle(by: .value("Series", point.series ?? chart.title))
                .symbol(by: .value("Series", point.series ?? chart.title))
                .interpolationMethod(.catmullRom)
        case .donut:
            SectorMark(angle: .value(chart.unit ?? "Value", max(0, point.value)), innerRadius: .ratio(0.55), angularInset: 1)
                .foregroundStyle(by: .value("Label", point.label))
        }
    }
}

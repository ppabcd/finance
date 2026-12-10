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
                AxisValueLabel { Text(value.as(Double.self).map(Self.compact) ?? "") }
            }
        }
        .chartLegend(hasSeries || chart.kind == .donut ? .visible : .hidden)
    }

    /// 4000000 as "4 jt", 2500 as "2,5 rb": short enough for an axis.
    static func compact(_ value: Double) -> String {
        value.formatted(.number.notation(.compactName).locale(Locale(identifier: "id_ID")))
    }

    private var hasSeries: Bool {
        chart.points.contains { $0.series != nil }
    }

    @ChartContentBuilder private func mark(for point: ChartVisual.Point) -> some ChartContent {
        switch chart.kind {
        case .bar:
            BarMark(x: .value("Label", point.label), y: .value(chart.unit ?? "Value", point.value))
                .foregroundStyle(by: .value("Series", point.series ?? chart.title))
                .position(by: .value("Series", point.series ?? ""))
        case .line:
            LineMark(x: .value("Label", point.label), y: .value(chart.unit ?? "Value", point.value))
                .foregroundStyle(by: .value("Series", point.series ?? chart.title))
                .symbol(by: .value("Series", point.series ?? chart.title))
        case .donut:
            SectorMark(angle: .value(chart.unit ?? "Value", max(0, point.value)), innerRadius: .ratio(0.55), angularInset: 1)
                .foregroundStyle(by: .value("Label", point.label))
        }
    }
}

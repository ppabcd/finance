import SwiftUI

/// A table, chart or figures the assistant drew, as a card in the conversation. Every card opens in
/// its own window, larger and resizable.
struct VisualCard: View {
    let visual: AssistantVisual

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: VisualStyle.symbol(for: visual)).foregroundStyle(VisualStyle.tint(for: visual))
                Text(visual.title.isEmpty ? "Table" : visual.title).font(.callout.bold()).lineLimit(2)
                Spacer(minLength: 4)
                Button("Open in Window", systemImage: "macwindow.on.rectangle") { VisualWindows.open(visual) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Open in its own window")
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10)
                .fill(VisualStyle.tint(for: visual)).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { VisualWindows.open(visual) }
    }

    @ViewBuilder private var content: some View {
        switch visual {
        case .table(let table): TableVisualView(table: table, rowLimit: 8)
        case .chart(let chart): ChartVisualView(chart: chart).frame(height: 180)
        case .stats(let stats): FiguresView(stats: stats, isLarge: false)
        }
    }
}

/// A visual at full size in its own window: tables with sorting and Copy as CSV, charts with their
/// numbers underneath.
struct VisualDetail: View {
    let visual: AssistantVisual

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: VisualStyle.symbol(for: visual)).foregroundStyle(VisualStyle.tint(for: visual)).font(.title2)
                Text(visual.title.isEmpty ? "Table" : visual.title).font(.title2.bold())
                Spacer()
                if let table = Self.table(of: visual) {
                    Text("\(table.rows.count) rows").foregroundStyle(.secondary)
                    Button("Copy as CSV", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(table.csv, forType: .string)
                    }
                }
            }
            content
        }
        .padding(20)
        .frame(minWidth: 480, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var content: some View {
        switch visual {
        case .table(let table): ScrollView([.vertical, .horizontal]) { TableVisualView(table: table, rowLimit: nil) }
        case .chart(let chart):
            VSplitView {
                ChartVisualView(chart: chart).padding(.bottom, 8).frame(minHeight: 220)
                if let table = Self.table(of: visual) {
                    ScrollView { TableVisualView(table: table, rowLimit: nil).padding(.top, 8) }.frame(minHeight: 80)
                }
            }
        case .stats(let stats): ScrollView { FiguresView(stats: stats, isLarge: true) }
        }
    }

    /// The rows behind a table or chart, for copying and reading exact values.
    static func table(of visual: AssistantVisual) -> TableVisual? {
        switch visual {
        case .table(let table): return table
        case .chart(let chart):
            let hasSeries = chart.points.contains { $0.series != nil }
            let columns = hasSeries ? ["Label", "Series", chart.unit ?? "Value"] : ["Label", chart.unit ?? "Value"]
            let rows = chart.points.map { point in
                let value = point.value.formatted(.number.precision(.fractionLength(0...2)))
                return hasSeries ? [point.label, point.series ?? "", value] : [point.label, value]
            }
            return try? TableVisual(title: chart.title, columns: columns, rows: rows)
        case .stats: return nil
        }
    }
}

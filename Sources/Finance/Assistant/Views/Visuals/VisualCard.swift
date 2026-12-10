import SwiftUI

/// A table, chart or figures the assistant drew, as a card in the conversation.
struct VisualCard: View {
    let visual: AssistantVisual
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(visual.title).font(.callout.bold()).lineLimit(2)
                Spacer(minLength: 4)
                if case .table = visual {
                    Button("Open", systemImage: "arrow.up.left.and.arrow.down.right") { isOpen = true }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Open in a window to sort and copy")
                }
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .sheet(isPresented: $isOpen) {
            if case .table(let table) = visual { TableSheet(table: table) }
        }
    }

    @ViewBuilder private var content: some View {
        switch visual {
        case .table(let table): TableVisualView(table: table, rowLimit: 8)
        case .chart(let chart): ChartVisualView(chart: chart).frame(height: 180)
        case .stats(let stats): FiguresView(stats: stats)
        }
    }
}

/// The whole table in its own resizable sheet: sort by a column, copy as CSV.
struct TableSheet: View {
    let table: TableVisual
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(table.title).font(.headline)
                Spacer()
                Text("\(table.rows.count) rows").font(.caption).foregroundStyle(.secondary)
                Button("Copy as CSV") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(table.csv, forType: .string)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            ScrollView([.vertical, .horizontal]) { TableVisualView(table: table, rowLimit: nil) }
        }
        .padding(16)
        .frame(minWidth: 560, idealWidth: 760, minHeight: 360, idealHeight: 520)
    }
}

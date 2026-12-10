import SwiftUI

/// A table as a grid. Clicking a column's title sorts by it; numbers sort by value and sit right.
struct TableVisualView: View {
    let table: TableVisual
    /// How many rows to show, with a note for the rest; nil shows them all.
    let rowLimit: Int?
    @State private var sortColumn: Int?
    @State private var ascending = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow { ForEach(table.columns.indices, id: \.self, content: header) }
                Divider()
                ForEach(Array(shownRows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(row.indices, id: \.self) { column in
                            Text(row[column]).font(.caption.monospacedDigit())
                                .foregroundStyle(VisualStyle.color(for: TableVisual.tone(of: row[column])))
                                .gridColumnAlignment(table.isNumeric(column: column) ? .trailing : .leading)
                        }
                    }
                }
            }
            .textSelection(.enabled)
            if let rowLimit, table.rows.count > rowLimit {
                Text("\(table.rows.count - rowLimit) more rows: open the table to see them all")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func header(_ column: Int) -> some View {
        Button {
            if sortColumn == column { ascending.toggle() } else { sortColumn = column; ascending = true }
        } label: {
            HStack(spacing: 2) {
                Text(table.columns[column]).font(.caption.bold())
                if sortColumn == column { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.caption2) }
            }
        }
        .buttonStyle(.plain)
    }

    private var shownRows: [[String]] {
        let sorted = sortColumn.map(sortedRows(by:)) ?? table.rows
        return rowLimit.map { Array(sorted.prefix($0)) } ?? sorted
    }

    private func sortedRows(by column: Int) -> [[String]] {
        let numeric = table.isNumeric(column: column)
        let ordered = table.rows.sorted { left, right in
            if numeric { return (VisualNumber.value(of: left[column]) ?? 0) < (VisualNumber.value(of: right[column]) ?? 0) }
            return left[column].localizedStandardCompare(right[column]) == .orderedAscending
        }
        return ascending ? ordered : ordered.reversed()
    }
}

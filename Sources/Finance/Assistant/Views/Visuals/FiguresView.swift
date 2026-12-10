import SwiftUI

/// Headline figures side by side, each with an optional note and trend arrow.
struct FiguresView: View {
    let stats: StatsVisual

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8, alignment: .topLeading)], spacing: 8) {
            ForEach(Array(stats.figures.enumerated()), id: \.offset) { _, figure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(figure.label).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 3) {
                        Text(figure.value).font(.title3.monospacedDigit().bold()).minimumScaleFactor(0.6).lineLimit(1)
                        if let arrow = arrow(for: figure.trend) { Image(systemName: arrow).font(.caption).foregroundStyle(.secondary) }
                    }
                    if let note = figure.note { Text(note).font(.caption2).foregroundStyle(.secondary) }
                }
                .textSelection(.enabled)
            }
        }
    }

    private func arrow(for trend: String?) -> String? {
        switch trend {
        case "up": "arrow.up.right"
        case "down": "arrow.down.right"
        default: nil
        }
    }
}

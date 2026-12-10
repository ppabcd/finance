import SwiftUI

/// Headline figures as tiles, washed green or red by whether they are good or bad news.
struct FiguresView: View {
    let stats: StatsVisual
    /// Bigger tiles and type, for the figures' own window.
    let isLarge: Bool

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: isLarge ? 180 : 120), spacing: 8, alignment: .topLeading)], spacing: 8) {
            ForEach(Array(stats.figures.enumerated()), id: \.offset) { _, figure in
                tile(figure)
            }
        }
    }

    private func tile(_ figure: StatsVisual.Figure) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(figure.label).font(isLarge ? .callout : .caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text(figure.value).font((isLarge ? Font.largeTitle : .title3).monospacedDigit().bold())
                    .foregroundStyle(VisualStyle.color(for: figure.tone)).minimumScaleFactor(0.5).lineLimit(1)
                if let arrow = arrow(for: figure.trend) {
                    Image(systemName: arrow).font(isLarge ? .title3 : .caption.bold()).foregroundStyle(VisualStyle.color(for: figure.tone))
                }
            }
            if let note = figure.note { Text(note).font(isLarge ? .callout : .caption2).foregroundStyle(.secondary) }
        }
        .padding(isLarge ? 14 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VisualStyle.fill(for: figure.tone), in: RoundedRectangle(cornerRadius: 8))
        .textSelection(.enabled)
    }

    private func arrow(for trend: String?) -> String? {
        switch trend {
        case "up": "arrow.up.right"
        case "down": "arrow.down.right"
        default: nil
        }
    }
}

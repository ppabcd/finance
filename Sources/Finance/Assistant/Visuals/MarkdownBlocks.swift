import Foundation

/// A model's reply split into the blocks Finance draws itself: headings, list items, paragraphs, and
/// Markdown tables (which become real tables). Inline styling (bold, code, links) is left in the text.
enum MarkdownBlock: Equatable {
    case heading(String)
    case bullet(String)
    case numbered(String, String)
    case paragraph(String)
    case table(TableVisual)

    static func blocks(in text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var lines = text.components(separatedBy: .newlines)[...]
        while let line = lines.first {
            if let table = takeTable(from: &lines) { blocks.append(.table(table)); continue }
            lines.removeFirst()
            if let block = block(for: line.trimmingCharacters(in: .whitespaces)) { blocks.append(block) }
        }
        return merged(blocks)
    }

    private static func block(for line: String) -> MarkdownBlock? {
        if line.isEmpty || line.allSatisfy({ "-*_".contains($0) }) { return nil }
        if line.hasPrefix("#") { return .heading(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) }
        for marker in ["- ", "* ", "• "] where line.hasPrefix(marker) { return .bullet(String(line.dropFirst(marker.count))) }
        if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
           line[line.index(after: dot)...].hasPrefix(" ") {
            return .numbered(String(line[..<dot]), line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces))
        }
        return .paragraph(line)
    }

    /// "| a | b |" lines with a "|---|" divider under the first.
    private static func takeTable(from lines: inout ArraySlice<String>) -> TableVisual? {
        let rows = lines.prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }
        guard rows.count >= 2, let divider = rows.dropFirst().first,
              divider.allSatisfy({ "|-: ".contains($0) }), let header = rows.first else { return nil }
        lines.removeFirst(rows.count)
        let cells = { (line: String) in
            line.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                .components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return try? TableVisual(title: "", columns: cells(header), rows: rows.dropFirst(2).map(cells))
    }

    /// Consecutive paragraph lines read as one paragraph.
    private static func merged(_ blocks: [MarkdownBlock]) -> [MarkdownBlock] {
        blocks.reduce(into: []) { result, block in
            if case .paragraph(let next) = block, case .paragraph(let previous)? = result.last {
                result[result.count - 1] = .paragraph(previous + "\n" + next)
            } else {
                result.append(block)
            }
        }
    }
}

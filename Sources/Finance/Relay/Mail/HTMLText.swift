import Foundation

/// Rough HTML-to-text, enough for the code extractor to see the words around a code.
enum HTMLText {
    private static let lineEnds = TextPattern(#"<br\s*/?>|</(p|div|tr|td|th|h\d|li|table)>"#, caseInsensitive: true)
    private static let tags = TextPattern("<[^<>]*>")
    private static let numericEntity = TextPattern("&#([0-9]{1,7});")
    private static let spacesAndTabs = TextPattern("[ \\t]+")
    private static let hiddenBlockStart = TextPattern(#"<(style|script|head)\b"#, caseInsensitive: true)
    private static let namedEntities = [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\"")]
    private static let largestCodePoint = 0x10FFFF

    static func readable(_ html: String) -> String {
        var text = tags.replacing(in: lineEnds.replacing(in: withoutHiddenBlocks(html), with: "\n"), with: " ")
        for (entity, replacement) in namedEntities {
            text = text.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
        }
        text = numericEntity.replacing(in: text) { groups in
            guard let number = Int(groups[1] ?? ""), number <= largestCodePoint, let scalar = Unicode.Scalar(number) else { return " " }
            return String(Character(scalar))
        }
        return spacesAndTabs.replacing(in: text, with: " ")
    }

    /// Drops <style>, <script> and <head> blocks in one forward pass.
    private static func withoutHiddenBlocks(_ html: String) -> String {
        let source = html as NSString
        var kept = ""
        var position = 0
        while let opening = hiddenBlockStart.firstMatch(in: html, from: position), let name = opening.groups[1] {
            kept += source.substring(with: NSRange(location: position, length: opening.range.location - position)) + " "
            let rest = NSRange(location: opening.range.location, length: source.length - opening.range.location)
            let closing = source.range(of: "</\(name)>", options: .caseInsensitive, range: rest)
            position = closing.location == NSNotFound ? source.length : NSMaxRange(closing)
        }
        return kept + source.substring(from: position)
    }
}

import Foundation

/// NSRegularExpression with the handful of operations the mail reader needs. Works on UTF-16
/// units, so "\r\n" stays two characters (Swift's Character would treat it as one).
struct TextPattern {
    private let expression: NSRegularExpression

    init(_ pattern: String, caseInsensitive: Bool = false) {
        // The patterns are literals in this module; a typo is a programming error caught by tests.
        expression = try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    func matches(_ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The first match's capture groups (index 0 is the whole match); nil when there is no match.
    func firstGroups(in text: String) -> [String?]? {
        guard let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return Self.groups(of: match, in: text)
    }

    func allGroups(in text: String) -> [[String?]] {
        expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { Self.groups(of: $0, in: text) }
    }

    func firstRange(in text: String) -> Range<String.Index>? {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)).flatMap { Range($0.range, in: text) }
    }

    func replacing(in text: String, with template: String) -> String {
        expression.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template
        )
    }

    /// Replaces each match with what `replacement` returns for its capture groups.
    func replacing(in text: String, using replacement: ([String?]) -> String) -> String {
        var result = ""
        var position = text.startIndex
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            result += text[position..<range.lowerBound] + replacement(Self.groups(of: match, in: text))
            position = range.upperBound
        }
        return result + text[position...]
    }

    /// The first match at or after a UTF-16 offset, with its range in UTF-16 units.
    func firstMatch(in text: String, from offset: Int) -> (range: NSRange, groups: [String?])? {
        let length = (text as NSString).length
        guard offset <= length,
              let match = expression.firstMatch(in: text, range: NSRange(location: offset, length: length - offset))
        else { return nil }
        return (match.range, Self.groups(of: match, in: text))
    }

    /// The text between matches, like JavaScript's `split` with a regex.
    func split(_ text: String) -> [String] {
        let source = text as NSString
        var pieces: [String] = []
        var position = 0
        for match in expression.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            pieces.append(source.substring(with: NSRange(location: position, length: match.range.location - position)))
            position = NSMaxRange(match.range)
        }
        return pieces + [source.substring(from: position)]
    }

    private static func groups(of match: NSTextCheckingResult, in text: String) -> [String?] {
        (0..<match.numberOfRanges).map { index in Range(match.range(at: index), in: text).map { String(text[$0]) } }
    }
}

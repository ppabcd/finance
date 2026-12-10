import Foundation

/// Text from receipts, cleaned before it leaves the Mac: long digit runs (account, card and phone
/// numbers) keep only their last four digits.
enum SensitiveText {
    private static let minimumDigits = 8
    /// Groups of three or more digits joined by single spaces or dashes: account, card and phone
    /// numbers, but not dates (2026-12-01) or amounts (1.250.000).
    private static let longNumber = try? NSRegularExpression(pattern: "\\d{3,}(?:[ -]\\d{3,})*")

    static func masked(_ text: String) -> String {
        guard let longNumber else { return text }
        var result = text
        let matches = longNumber.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let digits = result[range].filter(\.isNumber)
            guard digits.count >= minimumDigits else { continue }
            result.replaceSubrange(range, with: "••••" + digits.suffix(4))
        }
        return result
    }
}

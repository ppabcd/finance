import Foundation

/// Finds the code in Gmail's forwarding confirmation (or any code-like email). Scores every
/// code-shaped token by how close it sits to words like "code" / "kode" / "verification",
/// so order numbers, prices and years lose.
enum CodeExtractor {
    private static let maximumLines = 400
    private static let minimumScore = 5
    private static let keyword = TextPattern(
        "\\b(code|kode|otp|verification|verify|verifikasi|one[- ]?time|passcode|pin|security|"
            + "confirmation|konfirmasi|token|sign[- ]?in|log[- ]?in|masuk)\\b",
        caseInsensitive: true
    )
    private static let notACodeContext = TextPattern(
        "\\b(rp|idr|usd|total|amount|jumlah|harga|order|pesanan|invoice|phone|telp|hp|no\\.?)\\b", caseInsensitive: true
    )
    /// 123 456 / 123-456, 4–10 digits, or 6–8 uppercase letters and digits (at least one of each),
    /// not glued to other characters, so prices (1.000), times, phone numbers and URLs don't match.
    private static let candidate = TextPattern(
        "(?<![A-Za-z0-9_$#.,/+-])"
            + "([0-9]{3}[ -][0-9]{3}|[0-9]{4,10}|(?=[A-Z0-9]*[0-9])(?=[A-Z0-9]*[A-Z])[A-Z0-9]{6,8})"
            + "(?![A-Za-z0-9_,/-]|\\.[A-Za-z0-9_])"
    )
    private static let year = TextPattern("^(19|20)[0-9]{2}$")
    private static let sixDigits = TextPattern("^[0-9]{6}$")
    private static let fourToEightDigits = TextPattern("^[0-9]{4,8}$")
    /// Gmail confirms a new forwarding address with a link; only Google's own mail settings count.
    private static let gmailConfirmationLink = TextPattern(#"https://(?:mail-settings|mail)\.google\.com/mail/[^\s"'<>]+"#)

    /// Subject and plain text first; the HTML version only when they had no code.
    static func code(in mail: MailMessage) -> String? {
        code(subject: mail.subject, text: mail.plainText) ?? code(subject: mail.subject, text: mail.htmlText())
    }

    static func code(subject: String, text: String) -> String? {
        let bodyLines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let lines = Array(([subject.trimmingCharacters(in: .whitespacesAndNewlines)] + bodyLines.filter { !$0.isEmpty })
            .prefix(maximumLines))
        let scored = lines.enumerated().flatMap { index, line in
            let context = LineContext(line: line, previousLine: index > 0 ? lines[index - 1] : "", isSubject: index == 0)
            return candidate.allGroups(in: line).compactMap { $0[1] }.map { (code: compact($0), score: context.score(of: compact($0))) }
        }
        // The first of equally scored candidates wins, as in the Worker.
        var best: (code: String, score: Int)?
        for found in scored where found.score >= minimumScore && found.score > (best?.score ?? Int.min) {
            best = found
        }
        return best?.code
    }

    static func gmailConfirmationLink(in mail: MailMessage) -> String? {
        let found = gmailConfirmationLink.firstGroups(in: mail.plainText) ?? gmailConfirmationLink.firstGroups(in: mail.htmlSource)
        return found?[0]?.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func compact(_ candidate: String) -> String {
        candidate.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
    }

    private struct LineContext {
        let line: String
        let previousLine: String
        let isSubject: Bool

        func score(of candidate: String) -> Int {
            keywordScore + shapeScore(of: candidate) + (isSubject ? 1 : 0) - penalty(for: candidate)
        }

        private var keywordScore: Int {
            if keyword.matches(line) { return 5 }
            return keyword.matches(previousLine) ? 3 : 0
        }

        private func shapeScore(of candidate: String) -> Int {
            if sixDigits.matches(candidate) { return 3 }
            return fourToEightDigits.matches(candidate) ? 2 : 0
        }

        private func penalty(for candidate: String) -> Int {
            (year.matches(candidate) ? 4 : 0) + (notACodeContext.matches(line) ? 3 : 0)
        }
    }
}

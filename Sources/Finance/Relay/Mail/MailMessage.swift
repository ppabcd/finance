import Foundation

/// Minimal RFC 5322 / MIME reader, moved here from the relay Worker: just enough to get the
/// sender, the subject and readable text out of an email. `raw` is latin1 (one character per
/// byte) so every part can be re-decoded with its own transfer encoding and charset.
struct MailMessage {
    let from: String
    let subject: String
    let plainText: String
    private let htmlParts: [String]

    init(raw: String) {
        let message = MailSection(text: raw)
        var parts = TextParts()
        parts.collect(message, depth: 0)
        from = MailDecoding.headerWords(message.headers["from"] ?? "")
        subject = MailDecoding.headerWords(message.headers["subject"] ?? "")
        plainText = parts.plain.joined(separator: "\n")
        htmlParts = parts.html
    }

    var htmlSource: String { htmlParts.joined(separator: "\n") }

    /// Turning HTML into text is the slowest step, so it only happens when the plain part had no code.
    func htmlText() -> String {
        htmlParts.map(HTMLText.readable).joined(separator: "\n")
    }
}

/// One header block and the body after it.
private struct MailSection {
    private static let blankLine = TextPattern(#"\r?\n\r?\n"#)
    private static let foldedLine = TextPattern(#"\r?\n[ \t]+"#)
    private static let lineBreak = TextPattern(#"\r?\n"#)

    let headers: [String: String]
    let body: String

    init(text: String) {
        let source = text as NSString
        guard let separator = Self.blankLine.firstMatch(in: text, from: 0) else {
            self.init(headers: Self.headers(in: text), body: "")
            return
        }
        self.init(
            headers: Self.headers(in: source.substring(to: separator.range.location)),
            body: source.substring(from: NSMaxRange(separator.range))
        )
    }

    private init(headers: [String: String], body: String) {
        self.headers = headers
        self.body = body
    }

    /// The first of a repeated header wins, as in the Worker.
    private static func headers(in head: String) -> [String: String] {
        var headers: [String: String] = [:]
        for line in lineBreak.split(foldedLine.replacing(in: head, with: " ")) {
            let source = line as NSString
            let colon = source.range(of: ":").location
            guard colon != NSNotFound, colon > 0 else { continue }
            let name = source.substring(to: colon).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if headers[name] == nil {
                headers[name] = source.substring(from: colon + 1).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return headers
    }
}

/// The text/plain and text/html parts found so far, at most four multipart levels deep.
private struct TextParts {
    private static let maximumDepth = 4
    private static let multipart = TextPattern("^multipart/", caseInsensitive: true)
    private static let textType = TextPattern("^text/(plain|html)", caseInsensitive: true)
    private static let htmlType = TextPattern("^text/html", caseInsensitive: true)
    private static let boundary = TextPattern(#"boundary="?([^";]+)"?"#, caseInsensitive: true)
    private static let charset = TextPattern(#"charset="?([^";\s]+)"?"#, caseInsensitive: true)
    private static let leadingLineBreak = TextPattern(#"^\r?\n"#)

    var plain: [String] = []
    var html: [String] = []

    mutating func collect(_ section: MailSection, depth: Int) {
        let contentType = section.headers["content-type"] ?? "text/plain"
        if Self.multipart.matches(contentType) { return collectMultipart(section, depth: depth) }
        guard Self.textType.matches(contentType) else { return }
        let charset = Self.charset.firstGroups(in: contentType)?[1] ?? "utf-8"
        let encoding = section.headers["content-transfer-encoding"] ?? ""
        let decoded = MailDecoding.body(section.body, transferEncoding: encoding, charset: charset)
        if Self.htmlType.matches(contentType) { html.append(decoded) } else { plain.append(decoded) }
    }

    private mutating func collectMultipart(_ section: MailSection, depth: Int) {
        let contentType = section.headers["content-type"] ?? ""
        guard depth < Self.maximumDepth, let boundary = Self.boundary.firstGroups(in: contentType)?[1] else { return }
        let pieces = section.body.components(separatedBy: "--\(boundary)").dropFirst().filter { !$0.hasPrefix("--") }
        for piece in pieces {
            collect(MailSection(text: Self.leadingLineBreak.replacing(in: piece, with: "")), depth: depth + 1)
        }
    }
}

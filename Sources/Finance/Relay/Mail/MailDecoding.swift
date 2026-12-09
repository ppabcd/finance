import Foundation

/// Transfer encodings and charsets, mirroring the relay Worker's reader. Text is handled as
/// latin1 (one character per byte) until a part's own charset turns it into real text.
enum MailDecoding {
    private static let encodedWord = TextPattern(#"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#)
    private static let adjacentEncodedWords = TextPattern(#"\?=\s+=\?"#)
    private static let softLineBreak = TextPattern(#"=\r?\n"#)
    private static let nonBase64 = TextPattern("[^A-Za-z0-9+/=]")

    static func latin1Text(_ bytes: Data) -> String {
        String(decoding: bytes.map { UInt16($0) }, as: UTF16.self)
    }

    static func latin1Bytes(_ text: String) -> Data {
        Data(text.utf16.map { UInt8(truncatingIfNeeded: $0) })
    }

    static func body(_ body: String, transferEncoding: String, charset: String) -> String {
        let lowered = transferEncoding.lowercased()
        if lowered.contains("base64") { return decode(base64Bytes(body), charset: charset) }
        if lowered.contains("quoted-printable") { return decode(quotedPrintableBytes(body), charset: charset) }
        return decode(latin1Bytes(body), charset: charset)
    }

    /// RFC 2047 encoded words ("=?UTF-8?B?...?=") in a header value.
    static func headerWords(_ value: String) -> String {
        let joined = adjacentEncodedWords.replacing(in: value, with: "?==?")
        let plain = decode(latin1Bytes(joined), charset: "utf-8")
        return encodedWord.replacing(in: plain) { groups in
            let charset = groups[1] ?? "utf-8"
            let text = groups[3] ?? ""
            let isBase64 = (groups[2] ?? "").lowercased() == "b"
            let bytes = isBase64 ? base64Bytes(text) : quotedPrintableBytes(text.replacingOccurrences(of: "_", with: " "))
            return decode(bytes, charset: charset)
        }
    }

    static func base64Bytes(_ text: String) -> Data {
        var cleaned = nonBase64.replacing(in: text, with: "")
        cleaned += String(repeating: "=", count: (4 - cleaned.count % 4) % 4)
        return Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) ?? Data()
    }

    static func quotedPrintableBytes(_ text: String) -> Data {
        let units = Array(softLineBreak.replacing(in: text, with: "").utf16)
        var bytes = Data()
        var index = 0
        while index < units.count {
            if units[index] == 0x3D, index + 2 < units.count, let byte = hexByte(units[index + 1], units[index + 2]) {
                bytes.append(byte)
                index += 3
            } else {
                bytes.append(UInt8(truncatingIfNeeded: units[index]))
                index += 1
            }
        }
        return bytes
    }

    /// Unknown charset labels fall back to UTF-8, as the Worker's TextDecoder did.
    static func decode(_ bytes: Data, charset: String) -> String {
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(charset.trimmingCharacters(in: .whitespaces) as CFString)
        if cfEncoding != kCFStringEncodingInvalidId {
            let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
            if let text = String(data: bytes, encoding: encoding) { return text }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func hexByte(_ high: UInt16, _ low: UInt16) -> UInt8? {
        guard let highScalar = Unicode.Scalar(high), let lowScalar = Unicode.Scalar(low) else { return nil }
        return UInt8(String([Character(highScalar), Character(lowScalar)]), radix: 16)
    }
}

import Foundation

/// Turns receipt text such as "Rp1.250.000,00", "IDR 1,250,000.00" or "-Rp2.500,00" into Money.
struct MoneyReading {
    let locale: ResolvedLocale

    func money(in text: String, currency: String? = nil) -> Money? {
        let digitsStart = text.firstIndex(where: \.isNumber) ?? text.endIndex
        let isNegative = text[..<digitsStart].contains("-")
        let number = String(text[digitsStart...].filter { $0.isNumber || String($0) == locale.decimal })
        let normalized = number.replacingOccurrences(of: locale.decimal, with: ".")
        guard !number.isEmpty, let amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let written = Self.currencyCode(in: text)
        return Money(amount: isNegative ? -amount : amount, currency: currency ?? written ?? locale.currency)
    }

    /// A three-letter code written in the amount ("IDR 1,000.00", "USD 10,00"); "Rp" means rupiah.
    private static func currencyCode(in text: String) -> String? {
        if text.contains("Rp") { return "IDR" }
        let code = text.split(whereSeparator: { !$0.isLetter }).first { $0.count == 3 && $0.allSatisfy(\.isUppercase) }
        return code.map { String($0) }
    }
}

/// Parses receipt dates with the template's formats in its time zone, first in its language and then
/// in English (one bank writes "Desember" in one receipt and "Dec" in the next). A trailing zone
/// name such as "WIB" is dropped first: the template's time zone already says the same.
struct DateReading {
    let locale: ResolvedLocale

    func date(in text: String) -> Date? {
        let cleaned = Self.withoutZoneName(Self.withPlainSeparators(text))
        let formatter = DateFormatter()
        formatter.timeZone = locale.timeZone
        formatter.isLenient = false
        let languages = locale.language == "en" ? ["en"] : [locale.language, "en"]
        for language in languages {
            formatter.locale = Locale(identifier: language)
            if let date = Self.date(in: cleaned, formats: locale.dateFormats, formatter: formatter) { return date }
        }
        return nil
    }

    /// An email Date header such as "Wed, 2 Dec 2026 18:21:05 +0700 (WIB)".
    static func emailDate(in text: String) -> Date? {
        let withoutComment = text.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let formats = ["EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z"]
        return date(in: withoutComment.trimmingCharacters(in: .whitespaces), formats: formats, formatter: formatter)
    }

    private static func date(in text: String, formats: [String], formatter: DateFormatter) -> Date? {
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    /// "09 Oct 2026 | 08:36:01" and "09 Oktober 2026 , 08:36:01" both become "09 … 2026, 08:36:01".
    private static func withPlainSeparators(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*[|,]\s*"#, with: ", ", options: .regularExpression)
    }

    private static func withoutZoneName(_ text: String) -> String {
        let words = text.split(separator: " ")
        guard let last = words.last, ["WIB", "WITA", "WIT"].contains(String(last)) else { return text }
        return words.dropLast().joined(separator: " ")
    }
}

enum AccountReading {
    /// A run of mask characters ("••••", "****", "xxxx"). A lone "•" is a separator ("Pocket • 1234").
    private static let mask = try? NSRegularExpression(pattern: "[*•x]{2,}")

    /// The visible end of an account or card number, at most four digits: the digit group after the
    /// last mask when it is masked ("1234****56" -> "56"), otherwise the last four digits.
    static func lastFour(of text: String) -> String? {
        if let group = digitsAfterLastMask(in: text) { return String(group.suffix(4)) }
        let digits = text.filter(\.isNumber)
        return digits.count >= 4 ? String(digits.suffix(4)) : nil
    }

    private static func digitsAfterLastMask(in text: String) -> Substring? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = mask?.matches(in: text, range: range).last,
              let end = Range(match.range, in: text)?.upperBound else { return nil }
        let group = text[end...].drop { !$0.isNumber }.prefix(while: \.isNumber)
        return group.isEmpty ? nil : group
    }
}

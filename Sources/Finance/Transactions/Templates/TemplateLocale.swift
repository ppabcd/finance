import Foundation

/// How a template's numbers and dates are written. A preset fills in whatever the template leaves out.
struct TemplateLocale: Decodable {
    var preset: String?
    var currency: String?
    var grouping: String?
    var decimal: String?
    var timeZone: String?
    var language: String?
    var dateFormats: [String]?

    private static let presets: [String: TemplateLocale] = [
        "id-ID": TemplateLocale(
            currency: "IDR", grouping: ".", decimal: ",", timeZone: "Asia/Jakarta", language: "id",
            dateFormats: ["dd MMM yyyy HH:mm:ss", "dd MMMM yyyy HH:mm"]
        ),
        "en-ID": TemplateLocale(
            currency: "IDR", grouping: ",", decimal: ".", timeZone: "Asia/Jakarta", language: "en",
            dateFormats: ["dd MMM yyyy HH:mm:ss", "dd MMMM yyyy HH:mm"]
        ),
    ]

    var resolved: ResolvedLocale {
        let base = preset.flatMap { Self.presets[$0] } ?? TemplateLocale()
        return ResolvedLocale(
            currency: currency ?? base.currency ?? "IDR",
            grouping: grouping ?? base.grouping ?? ".",
            decimal: decimal ?? base.decimal ?? ",",
            timeZone: TimeZone(identifier: timeZone ?? base.timeZone ?? "Asia/Jakarta") ?? .current,
            language: language ?? base.language ?? "en",
            dateFormats: dateFormats ?? base.dateFormats ?? []
        )
    }
}

struct ResolvedLocale {
    let currency: String
    let grouping: String
    let decimal: String
    let timeZone: TimeZone
    let language: String
    let dateFormats: [String]
}

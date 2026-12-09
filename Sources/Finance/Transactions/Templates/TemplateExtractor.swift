import Foundation

/// The strategy for one template: accepts its bank's verified senders, picks the variant whose
/// subject and required labels match, and fills that variant's fields.
struct TemplateExtractor: TransactionExtractor {
    let template: TransactionTemplate
    private let locale: ResolvedLocale

    init(template: TransactionTemplate) {
        self.template = template
        locale = template.locale.resolved
    }

    var id: String { template.id }

    func accepts(_ email: VerifiedEmail) -> Bool {
        email.domain == template.match.dkimDomain.lowercased()
            && template.match.from.contains { $0.lowercased() == email.from }
    }

    func extract(from email: VerifiedEmail) -> Transaction? {
        for variant in template.variants where Self.subject(email.subject, matches: variant.subject) {
            let layout = variant.layout ?? template.layout
            let text = ReceiptText(email: email, layout: layout, fieldLabels: Self.labels(in: template))
            guard variant.requires.allSatisfy(text.contains(label:)) else { continue }
            let reading = VariantReading(variant: variant, text: text, locale: locale)
            if let transaction = reading.transaction(source: "\(template.id)/\(variant.id)") { return transaction }
        }
        return nil
    }

    private static func subject(_ subject: String, matches pattern: String) -> Bool {
        subject.range(of: pattern, options: .regularExpression) != nil
    }

    /// Every label any variant reads: each one ends the value before it.
    private static func labels(in template: TransactionTemplate) -> Set<String> {
        Set(template.variants.flatMap { $0.fields.values.flatMap { $0.labels ?? [] } })
    }
}

/// Reads one variant's fields out of a receipt. A required field that is missing or unreadable
/// means this variant doesn't fit, so no half-read transaction is ever returned.
private struct VariantReading {
    let variant: TransactionTemplate.Variant
    let text: ReceiptText
    let locale: ResolvedLocale

    func transaction(source: String) -> Transaction? {
        var values: [String: TransactionValue] = [:]
        for (name, rule) in variant.fields {
            let found = rawValue(of: rule)
            if let allowed = rule.oneOf, let found, !allowed.contains(found.text) { return nil }
            let value = found.flatMap { self.value(of: rule, found: $0) }
            if value == nil && rule.optional != true { return nil }
            values[name] = value
        }
        return Self.transaction(kind: variant.kind, values: values, source: source)
    }

    private func value(of rule: FieldRule, found: (text: String, currency: String?)) -> TransactionValue? {
        guard !(rule.empty ?? []).contains(found.text) else { return nil }
        switch rule.type {
        case .money: return MoneyReading(locale: locale).money(in: found.text, currency: found.currency).map(TransactionValue.money)
        case .date where rule.header == .date: return DateReading.emailDate(in: found.text).map(TransactionValue.date)
        case .date: return DateReading(locale: locale).date(in: found.text).map(TransactionValue.date)
        case .text: return .text(found.text)
        case .account: return AccountReading.lastFour(of: found.text).map(TransactionValue.text)
        }
    }

    private func rawValue(of rule: FieldRule) -> (text: String, currency: String?)? {
        if rule.header == .date { return text.dateHeader.isEmpty ? nil : (text.dateHeader, nil) }
        if let side = rule.party { return Self.line(rule.line ?? 0, of: text.partyLines(side)).map { ($0, nil) } }
        if let line = rule.line {
            let lines = rule.labels?.lazy.compactMap(text.valueLines(forLabel:)).first
            return lines.flatMap { Self.line(line, of: $0) }.map { ($0, nil) }
        }
        if let label = rule.labels?.lazy.compactMap(text.value(forLabel:)).first { return (label, nil) }
        guard let pattern = rule.labelPattern.flatMap({ try? NSRegularExpression(pattern: $0) }),
              let match = text.value(forLabelMatching: pattern) else { return nil }
        return (match.value, Self.currency(in: match.label, pattern: pattern))
    }

    private static func line(_ index: Int, of lines: [String]) -> String? {
        lines.indices.contains(index) ? lines[index] : nil
    }

    private static func currency(in label: String, pattern: NSRegularExpression) -> String? {
        guard let match = pattern.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)),
              let range = Range(match.range(withName: "currency"), in: label) else { return nil }
        return String(label[range])
    }

    private static func transaction(kind: Transaction.Kind, values: [String: TransactionValue], source: String) -> Transaction? {
        guard case .money(let amount) = values["amount"], case .date(let occurredAt) = values["occurredAt"] else { return nil }
        var transaction = Transaction(kind: kind, amount: amount, occurredAt: occurredAt, source: source)
        transaction.counterparty = values["counterparty"]?.text
        transaction.instrument = (values["card"] ?? values["account"])?.text
        transaction.reference = values["reference"]?.text
        transaction.channel = values["channel"]?.text
        let core: Set = ["amount", "occurredAt", "counterparty", "card", "account", "reference", "channel"]
        transaction.extras = values.filter { !core.contains($0.key) }
        return transaction
    }
}

extension TransactionValue {
    var text: String? {
        if case .text(let text) = self { return text }
        return nil
    }
}

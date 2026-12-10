import Foundation

/// Finance's own tools: the model reads months and transactions, and may set a category (which
/// asks the owner first). Account numbers, card digits and bank references are never handed out.
@MainActor
final class LedgerTools: ToolSource {
    static let origin = "Finance"
    private static let listLimit = 150
    private static let defaultListCount = 40

    private let ledger: TransactionLedger
    private let calendar: Calendar

    init(ledger: TransactionLedger, calendar: Calendar = .current) {
        self.ledger = ledger
        self.calendar = calendar
    }

    var definitions: [ToolDefinition] {
        let categories = (try? ledger.storedContents().categoryNames) ?? SpendingCategory.defaults
        return Self.definitions(categories: categories)
    }

    private static func definitions(categories: [String]) -> [ToolDefinition] { [
        Self.tool(
            "get_month_summary",
            "Totals for one calendar month: spent and received per currency, spending by category, "
                + "the biggest counterparties, and how many receipts couldn't be read. Transfers between "
                + "the owner's own accounts count as neither.",
            properties: ["month": Self.monthProperty]
        ),
        Self.tool(
            "list_transactions",
            "The transactions of one month, newest first, optionally only one kind or category. "
                + "Each has an id (for set_category), date, kind, amount, currency, bank, counterparty and category.",
            properties: [
                "month": Self.monthProperty,
                "kind": ["type": "string", "enum": ["expense", "income", "transfer-out", "refund"]],
                "category": ["type": "string", "description": "Only this category"],
                "bank": ["type": "string", "description": "Only this bank or e-wallet, e.g. BCA or blu"],
                "limit": ["type": "integer", "description": "How many, newest first (default 40, at most 150)"],
            ]
        ),
        Self.tool(
            "set_category",
            "Sets the category of one transaction to one of the owner's categories.",
            properties: [
                "transaction_id": ["type": "string"],
                "category": ["type": "string", "enum": .array(categories.map(JSONValue.string))],
            ]
        ),
    ] }

    func call(_ tool: ToolDefinition, arguments: JSONValue) async -> ToolResult {
        do {
            switch tool.name {
            case "get_month_summary": return try summary(arguments)
            case "list_transactions": return try list(arguments)
            case "set_category": return try setCategory(arguments)
            default: return .failure("Unknown tool \(tool.name).")
            }
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func summary(_ arguments: JSONValue) throws -> ToolResult {
        let (month, entries) = try monthEntries(arguments)
        let report = LedgerReport(entries: entries, month: month)
        return ToolResult(text: report.summary.encodedText, isError: false)
    }

    private func list(_ arguments: JSONValue) throws -> ToolResult {
        let (month, entries) = try monthEntries(arguments)
        let chosen = entries.filter { Self.matches($0, arguments) }
        let count = min(Self.listLimit, max(1, arguments["limit"]?.numberValue.map(Int.init) ?? Self.defaultListCount))
        let rows = LedgerReport(entries: chosen, month: month).rows.prefix(count)
        let note: JSONValue = chosen.count > count ? .string("Only the newest \(count) of \(chosen.count) shown.") : .null
        return ToolResult(text: JSONValue.object(["transactions": .array(Array(rows)), "note": note]).encodedText, isError: false)
    }

    /// The list's filters: kind and category exactly, bank by part of its name ("BCA" finds "BCA (myBCA)").
    private static func matches(_ entry: LedgerEntry, _ arguments: JSONValue) -> Bool {
        let kind = arguments["kind"]?.stringValue
        let category = arguments["category"]?.stringValue
        let bank = arguments["bank"]?.stringValue
        return (kind == nil || entry.transaction?.kind.rawValue == kind)
            && (category == nil || entry.category?.caseInsensitiveCompare(category ?? "") == .orderedSame)
            && (bank == nil || BankNames.name(of: entry).localizedCaseInsensitiveContains(bank ?? ""))
    }

    private func setCategory(_ arguments: JSONValue) throws -> ToolResult {
        guard let id = arguments["transaction_id"]?.stringValue else { return .failure("transaction_id is missing.") }
        let contents = try ledger.storedContents()
        let answer = arguments["category"]?.stringValue ?? ""
        guard let category = SpendingCategory.matching(answer, in: contents.categoryNames) else {
            return .failure("Use one of: " + contents.categoryNames.joined(separator: ", "))
        }
        guard contents.entries.contains(where: { $0.id == id }) else {
            return .failure("No transaction has the id \(id).")
        }
        try ledger.setCategory(category, forEntryID: id)
        return ToolResult(text: "Set to \(category).", isError: false)
    }

    private func monthEntries(_ arguments: JSONValue) throws -> (DateInterval, [LedgerEntry]) {
        let key = arguments["month"]?.stringValue ?? ""
        guard let month = MonthKey.month(for: key, calendar: calendar) else {
            throw LedgerToolError.badMonth(key)
        }
        let entries = try ledger.storedContents().entries
            .filter { month.holds($0.occurredDate) }
            .sorted { $0.occurredDate > $1.occurredDate }
        return (month, entries)
    }

    private static let monthProperty: JSONValue = [
        "type": "string", "description": "The month as YYYY-MM, e.g. 2026-12",
    ]

    /// Only set_category changes the ledger; the others read.
    private static func tool(_ name: String, _ description: String, properties: [String: JSONValue]) -> ToolDefinition {
        let changesLedger = name == "set_category"
        let required: [JSONValue] = changesLedger ? ["transaction_id", "category"] : ["month"]
        let schema: JSONValue = ["type": "object", "properties": .object(properties), "required": .array(required)]
        return ToolDefinition(
            name: name, description: description, inputSchema: schema,
            isReadOnly: !changesLedger, origin: origin, originalName: name
        )
    }
}

enum LedgerToolError: LocalizedError {
    case badMonth(String)

    var errorDescription: String? {
        switch self {
        case .badMonth(let given): "\"\(given)\" isn't a month. Write it as YYYY-MM."
        }
    }
}

import Foundation

/// Categories say what money was for. Finance starts with this list; the owner can add, rename,
/// remove and reorder them, and the assistant only ever picks one of the owner's.
enum SpendingCategory {
    static let defaults = [
        "Food & Drink", "Groceries", "Transport", "Shopping", "Bills & Utilities", "Health",
        "Entertainment", "Travel", "Education", "Top-up & E-wallet", "Fees & Charges",
        "Gifts & Donations", "Investment & Savings", "Salary & Income", "Transfer", "Other",
    ]
    static let maxNameLength = 40

    /// The answer as one of `categories`, ignoring case and spaces around it; nil for anything else.
    static func matching(_ answer: String, in categories: [String]) -> String? {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return categories.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }
}

enum CategoryError: LocalizedError, Equatable {
    case empty
    case tooLong
    case duplicate(String)

    var errorDescription: String? {
        switch self {
        case .empty: "A category needs a name."
        case .tooLong: "Keep category names under \(SpendingCategory.maxNameLength) characters."
        case .duplicate(let name): "There is already a category named \(name)."
        }
    }
}

extension LedgerContents {
    var categoryNames: [String] {
        customCategories ?? SpendingCategory.defaults
    }

    mutating func addCategory(_ name: String) throws {
        let clean = try validated(name, replacing: nil)
        customCategories = categoryNames + [clean]
    }

    /// Entries in the old category move to the new name.
    mutating func renameCategory(_ old: String, to name: String) throws {
        let clean = try validated(name, replacing: old)
        customCategories = categoryNames.map { $0 == old ? clean : $0 }
        for index in entries.indices where entries[index].category == old {
            entries[index].category = clean
        }
    }

    /// Entries in it become uncategorized.
    mutating func removeCategory(_ name: String) {
        customCategories = categoryNames.filter { $0 != name }
        for index in entries.indices where entries[index].category == name {
            entries[index].category = nil
        }
    }

    mutating func moveCategories(fromOffsets source: IndexSet, toOffset destination: Int) {
        var names = categoryNames
        names.move(fromOffsets: source, toOffset: destination)
        customCategories = names
    }

    mutating func resetCategories() {
        customCategories = nil
        let kept = Set(SpendingCategory.defaults)
        for index in entries.indices where !kept.contains(entries[index].category ?? "") {
            entries[index].category = nil
        }
    }

    private func validated(_ name: String, replacing old: String?) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw CategoryError.empty }
        guard clean.count <= SpendingCategory.maxNameLength else { throw CategoryError.tooLong }
        let others = categoryNames.filter { $0 != old }
        if let existing = SpendingCategory.matching(clean, in: others) { throw CategoryError.duplicate(existing) }
        return clean
    }
}

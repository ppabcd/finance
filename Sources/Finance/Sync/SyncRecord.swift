import Foundation

/// One piece of the ledger as it is synced: a single entry, the owner's own accounts, or their
/// categories. Its logical name is never sent; the Worker sees only the name's HMAC as the id.
enum SyncRecord: Equatable {
    case entry(LedgerEntry)
    case accounts([OwnAccount])
    case categories([String])

    static let entryPrefix = "entry:"
    static let accountsName = "accounts"
    static let categoriesName = "categories"

    var name: String {
        switch self {
        case .entry(let entry): Self.entryPrefix + entry.id
        case .accounts: Self.accountsName
        case .categories: Self.categoriesName
        }
    }
}

/// Encoded as `{"name": <logical name>, "body": <JSON value>}`, the sealed plaintext of a record.
extension SyncRecord: Codable {
    private enum CodingKeys: String, CodingKey {
        case name
        case body
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        switch name {
        case Self.accountsName: self = .accounts(try container.decode([OwnAccount].self, forKey: .body))
        case Self.categoriesName: self = .categories(try container.decode([String].self, forKey: .body))
        default: self = try Self.entry(named: name, in: container)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        switch self {
        case .entry(let entry): try container.encode(entry, forKey: .body)
        case .accounts(let accounts): try container.encode(accounts, forKey: .body)
        case .categories(let names): try container.encode(names, forKey: .body)
        }
    }

    private static func entry(named name: String, in container: KeyedDecodingContainer<CodingKeys>) throws -> SyncRecord {
        let entry = try container.decode(LedgerEntry.self, forKey: .body)
        guard name == entryPrefix + entry.id else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: container, debugDescription: "Unknown record name.")
        }
        return .entry(entry)
    }
}

/// How the ledger maps onto records. The accounts record exists only while the owner has accounts,
/// and the categories record only while they changed the starting list, so deleting one of those
/// records means "none" and "the starting list".
extension LedgerContents {
    var syncRecords: [String: SyncRecord] {
        var records: [String: SyncRecord] = [:]
        for entry in entries { records[SyncRecord.entry(entry).name] = .entry(entry) }
        if !ownAccounts.isEmpty { records[SyncRecord.accountsName] = .accounts(ownAccounts) }
        if let customCategories { records[SyncRecord.categoriesName] = .categories(customCategories) }
        return records
    }

    func syncRecord(named name: String) -> SyncRecord? {
        switch name {
        case SyncRecord.accountsName: return ownAccounts.isEmpty ? nil : .accounts(ownAccounts)
        case SyncRecord.categoriesName: return customCategories.map(SyncRecord.categories)
        default: return entries.first { SyncRecord.entryPrefix + $0.id == name }.map(SyncRecord.entry)
        }
    }

    /// Puts a merged record in place; nil removes it. Entries stay unique by id.
    mutating func setSyncRecord(_ record: SyncRecord?, named name: String) {
        switch (name, record) {
        case (SyncRecord.accountsName, .accounts(let accounts)?): ownAccounts = accounts
        case (SyncRecord.accountsName, _): ownAccounts = []
        case (SyncRecord.categoriesName, .categories(let names)?): customCategories = names
        case (SyncRecord.categoriesName, _): customCategories = nil
        case (_, .entry(let entry)?): replaceEntry(entry)
        default: entries.removeAll { SyncRecord.entryPrefix + $0.id == name }
        }
    }

    private mutating func replaceEntry(_ entry: LedgerEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return entries.append(entry) }
        entries[index] = entry
    }
}

import Foundation

/// One line of the assistant conversation as the owner sees it.
struct ChatEntry: Codable, Equatable, Identifiable {
    enum Role: String, Codable {
        case owner
        case assistant
        /// A tool the assistant used, or a note from the app (an error, a refusal).
        case activity
        /// A table, chart or figures the assistant drew; its text is the title.
        case visual
    }

    var id = UUID()
    let role: Role
    let text: String
    var date = Date()
    var visual: AssistantVisual?
}

/// The assistant's sealed file: settings, the conversation, and the monthly reports.
struct AssistantContents: Codable, Equatable {
    var settings = AssistantSettings()
    var conversation: [ChatEntry] = []
    /// By month, as "2026-12".
    var reports: [String: String] = [:]
    /// The tables and charts drawn for each month's report.
    var reportVisuals: [String: [AssistantVisual]] = [:]

    init() {}

    /// Files written before a field existed still open: missing fields take their defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        settings = try container.decodeIfPresent(AssistantSettings.self, forKey: .settings) ?? AssistantSettings()
        conversation = try container.decodeIfPresent([ChatEntry].self, forKey: .conversation) ?? []
        reports = try container.decodeIfPresent([String: String].self, forKey: .reports) ?? [:]
        reportVisuals = try container.decodeIfPresent([String: [AssistantVisual]].self, forKey: .reportVisuals) ?? [:]
    }
}

/// A turn of conversation sent to a model: only what was said, not the tool calls behind it.
struct ConversationTurn: Equatable {
    enum Speaker {
        case owner
        case assistant
    }

    let speaker: Speaker
    let text: String

    static func turns(from conversation: [ChatEntry], last count: Int) -> [ConversationTurn] {
        conversation.compactMap { entry in
            switch entry.role {
            case .owner: ConversationTurn(speaker: .owner, text: entry.text)
            case .assistant: ConversationTurn(speaker: .assistant, text: entry.text)
            case .activity, .visual: nil
            }
        }
        .suffix(count)
        .map { $0 }
    }
}

enum MonthKey {
    static func key(for month: DateInterval, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month], from: month.start)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    static func month(for key: String, calendar: Calendar = .current) -> DateInterval? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, (1...12).contains(parts[1]) else { return nil }
        guard let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)) else { return nil }
        return MonthSummary.month(containing: start, calendar: calendar)
    }
}

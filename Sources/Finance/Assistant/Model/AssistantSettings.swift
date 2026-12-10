import Foundation

/// Where the assistant's language model runs. Apple Intelligence and Ollama stay on this Mac;
/// every other provider receives what the assistant sends it.
enum ModelProviderKind: String, Codable, CaseIterable, Identifiable {
    case appleIntelligence = "apple-intelligence"
    case anthropic
    case openAI = "openai"
    case deepSeek = "deepseek"
    case openRouter = "openrouter"
    case ollama
    case openAICompatible = "openai-compatible"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .anthropic: "Anthropic (Claude)"
        case .openAI: "OpenAI"
        case .deepSeek: "DeepSeek"
        case .openRouter: "OpenRouter"
        case .ollama: "Ollama (on this Mac)"
        case .openAICompatible: "Other (OpenAI-compatible)"
        }
    }

    var staysOnThisMac: Bool {
        self == .appleIntelligence || self == .ollama
    }

    var needsAPIKey: Bool {
        !staysOnThisMac && self != .openAICompatible
    }

    var acceptsAPIKey: Bool {
        !staysOnThisMac
    }

    /// Filled in when the owner picks the provider; they can change it.
    var suggestedModel: String {
        switch self {
        case .anthropic: "claude-opus-5-5"
        case .deepSeek: "deepseek-chat"
        case .appleIntelligence, .openAI, .openRouter, .ollama, .openAICompatible: ""
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .anthropic: "https://api.anthropic.com"
        case .openAI: "https://api.openai.com/v1"
        case .deepSeek: "https://api.deepseek.com/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .ollama: "http://localhost:11434/v1"
        case .appleIntelligence, .openAICompatible: ""
        }
    }

    var hasEditableBaseURL: Bool {
        self == .ollama || self == .openAICompatible
    }
}

/// One provider, model and endpoint in the owner's priority list. Each has its own API key in the
/// Keychain, so two keys for the same provider can follow each other.
struct ModelChoice: Codable, Equatable, Identifiable {
    var id = UUID()
    /// The owner's own label, e.g. "Claude (work key)".
    var label = ""
    var kind: ModelProviderKind = .appleIntelligence
    var model = ""
    var baseURL = ""

    var effectiveBaseURL: String {
        kind.hasEditableBaseURL && !baseURL.isEmpty ? baseURL : kind.defaultBaseURL
    }

    var displayName: String {
        let name = label.isEmpty ? kind.title : label
        return model.isEmpty ? name : "\(name) · \(model)"
    }
}

/// What the assistant may do on its own.
struct AssistantFeatures: Codable, Equatable {
    /// Gives new transactions a category as they arrive.
    var categorizesNewTransactions = false
    /// Tries receipts no template could read.
    var readsUnknownReceipts = false
}

/// Everything about the assistant the owner set, kept sealed with the conversation.
struct AssistantSettings: Codable, Equatable {
    var isEnabled = false
    /// Tried in order: when one fails (quota, rate limit, refused key, outage), the next answers.
    var models: [ModelChoice] = [ModelChoice()]
    var features = AssistantFeatures()
    var mcpServers: [MCPServerConfig] = []
    /// Tools that change something but that the owner lets run without asking each time, by the
    /// name the model sees.
    var preapprovedTools: Set<String> = []
}

/// One MCP server whose tools the assistant may use.
struct MCPServerConfig: Codable, Equatable, Identifiable {
    enum Transport: String, Codable, CaseIterable {
        case stdio
        case http
    }

    var id = UUID()
    var name = ""
    var isEnabled = true
    var transport = Transport.stdio
    /// For stdio: the program, its arguments, and its environment (often holding a token).
    var command = ""
    var arguments: [String] = []
    var environment: [String: String] = [:]
    /// For HTTP: the endpoint and its headers (often holding a token).
    var url = ""
    var headers: [String: String] = [:]
    /// For HTTP servers that sign in with OAuth but don't let apps register themselves.
    var oauthClientID: String?
    /// Tools the owner turned off: the model never sees them.
    var disabledTools: Set<String> = []
}

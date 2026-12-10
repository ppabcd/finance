import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model: nothing leaves this Mac. Needs macOS 26 and Apple Intelligence turned on.
/// Its context is small, so only the last few turns go with each message.
struct AppleIntelligenceClient: LanguageModelClient {
    static let historyTurns = 4
    static let toolResultLimit = 2500

    static var availability: String? {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { return "Apple Intelligence needs macOS 26 or later." }
        return AppleModelAvailability.problem
        #else
        return "This build of Finance was made without Apple Intelligence."
        #endif
    }

    func converse(_ request: ConversationRequest, tools: ToolBox) async throws -> String {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { throw AssistantError.unavailable(Self.availability ?? "") }
        if let problem = Self.availability { throw AssistantError.unavailable(problem) }
        try AppleLanguages.check(request.message)
        let all = await tools.definitions
        do {
            let bridged = all.map { AppleTool(definition: $0, tools: tools) }
            return try await AppleSession.respond(instructions: request.instructions, prompt: Self.prompt(for: request), tools: bridged)
        } catch AssistantError.contextTooLong where all.contains(where: { $0.origin != LedgerTools.origin }) {
            // The small on-device context is often filled by MCP tool definitions: try once with
            // Finance's own tools and no earlier turns.
            let own = all.filter { $0.origin == LedgerTools.origin }.map { AppleTool(definition: $0, tools: tools) }
            return try await AppleSession.respond(instructions: request.instructions, prompt: request.message, tools: own)
        }
        #else
        throw AssistantError.unavailable(Self.availability ?? "")
        #endif
    }

    func complete(instructions: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { throw AssistantError.unavailable(Self.availability ?? "") }
        if let problem = Self.availability { throw AssistantError.unavailable(problem) }
        try AppleLanguages.check(prompt)
        return try await AppleSession.respond(instructions: instructions, prompt: prompt, tools: [])
        #else
        throw AssistantError.unavailable(Self.availability ?? "")
        #endif
    }

    /// Earlier turns as text before the new message: the on-device session starts fresh each time.
    static func prompt(for request: ConversationRequest) -> String {
        let earlier = request.history.suffix(historyTurns).map { turn in
            (turn.speaker == .owner ? "Owner: " : "Assistant: ") + turn.text
        }
        guard !earlier.isEmpty else { return request.message }
        return "Conversation so far:\n" + earlier.joined(separator: "\n") + "\n\nOwner: " + request.message
    }
}

/// Skips Apple Intelligence at once for text in a language it doesn't support, rather than
/// waiting for its error. Short or unclear text is let through.
enum AppleLanguages {
    static func check(_ text: String) throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *), let language = dominantLanguage(of: text) else { return }
        let supported = SystemLanguageModel.default.supportedLanguages.compactMap { $0.languageCode?.identifier }
        if !supported.isEmpty && !supported.contains(language) { throw AssistantError.unsupportedLanguage }
        #endif
    }

    static func dominantLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1000)))
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence > 0.6 else { return nil }
        return Locale.Language(identifier: language.rawValue).languageCode?.identifier
    }
}

#if canImport(FoundationModels)
@available(macOS 26, *)
private enum AppleModelAvailability {
    static var problem: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): "This Mac can't run Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in System Settings first."
        case .unavailable(.modelNotReady): "Apple Intelligence is still downloading its model. Try again later."
        case .unavailable: "Apple Intelligence isn't available right now."
        }
    }
}

@available(macOS 26, *)
private enum AppleSession {
    static func respond(instructions: String, prompt: String, tools: [AppleTool]) async throws -> String {
        let session = LanguageModelSession(tools: tools, instructions: instructions)
        do {
            return try await session.respond(to: prompt).content
        } catch {
            throw AppleErrors.mapped(error)
        }
    }
}

/// Apple's errors as the assistant's, so the priority list knows to move on. macOS 27 replaced
/// GenerationError with LanguageModelError; both are read.
@available(macOS 26, *)
private enum AppleErrors {
    static func mapped(_ error: Error) -> Error {
        if #available(macOS 27, *), let modern = error as? LanguageModelError { return mapped(modern) }
        guard let generation = error as? LanguageModelSession.GenerationError else { return error }
        switch generation {
        case .exceededContextWindowSize: return AssistantError.contextTooLong
        case .unsupportedLanguageOrLocale: return AssistantError.unsupportedLanguage
        case .rateLimited: return AssistantError.unavailable("Apple Intelligence is busy. Try again in a moment.")
        case .guardrailViolation, .refusal: return AssistantError.refused("Apple Intelligence's safety checks stopped it.")
        default: return error
        }
    }

    @available(macOS 27, *)
    private static func mapped(_ error: LanguageModelError) -> Error {
        switch error {
        case .contextSizeExceeded: return AssistantError.contextTooLong
        case .unsupportedLanguageOrLocale: return AssistantError.unsupportedLanguage
        case .rateLimited, .timeout: return AssistantError.unavailable("Apple Intelligence is busy. Try again in a moment.")
        case .guardrailViolation, .refusal: return AssistantError.refused("Apple Intelligence's safety checks stopped it.")
        default: return error
        }
    }
}

/// One of the assistant's tools, offered to the on-device model. Arguments arrive as generated
/// content and go to the tool box as JSON, the same way every provider's calls do.
@available(macOS 26, *)
private struct AppleTool: Tool {
    let name: String
    let description: String
    let parameters: GenerationSchema
    private let tools: ToolBox

    init(definition: ToolDefinition, tools: ToolBox) {
        name = definition.name
        description = definition.description
        parameters = AppleSchema.schema(for: definition)
        self.tools = tools
    }

    /// Results are cut to fit the small on-device context; the model is told to ask for less.
    func call(arguments: GeneratedContent) async throws -> String {
        let parsed = (try? JSONValue.parse(arguments.jsonString)) ?? [:]
        let outcome = await tools.call(name: name, arguments: parsed)
        let text = outcome.isError ? "Error: \(outcome.text)" : outcome.text
        guard text.count > AppleIntelligenceClient.toolResultLimit else { return text }
        return String(text.prefix(AppleIntelligenceClient.toolResultLimit))
            + "\n[cut short: ask for less, e.g. a smaller limit, one kind or one category]"
    }
}

/// Turns a tool's JSON Schema into Apple's dynamic schema. Anything it can't express becomes text.
@available(macOS 26, *)
private enum AppleSchema {
    static func schema(for definition: ToolDefinition) -> GenerationSchema {
        let root = dynamic(definition.inputSchema, name: definition.name)
        let empty = DynamicGenerationSchema(name: definition.name, properties: [])
        return (try? GenerationSchema(root: root, dependencies: []))
            ?? (try? GenerationSchema(root: empty, dependencies: []))
            ?? GeneratedContent.generationSchema
    }

    static func dynamic(_ schema: JSONValue, name: String) -> DynamicGenerationSchema {
        if let choices = schema["enum"]?.arrayValue?.compactMap(\.stringValue), !choices.isEmpty {
            return DynamicGenerationSchema(name: name, description: schema["description"]?.stringValue, anyOf: choices)
        }
        switch schema["type"]?.stringValue {
        case "object": return object(schema, name: name)
        case "array": return DynamicGenerationSchema(arrayOf: dynamic(schema["items"] ?? [:], name: name + "_item"))
        case "integer": return DynamicGenerationSchema(type: Int.self)
        case "number": return DynamicGenerationSchema(type: Double.self)
        case "boolean": return DynamicGenerationSchema(type: Bool.self)
        default: return DynamicGenerationSchema(type: String.self)
        }
    }

    private static func object(_ schema: JSONValue, name: String) -> DynamicGenerationSchema {
        let required = Set((schema["required"]?.arrayValue ?? []).compactMap(\.stringValue))
        let properties = (schema["properties"]?.objectValue ?? [:]).sorted { $0.key < $1.key }.map { key, value in
            DynamicGenerationSchema.Property(
                name: key, description: value["description"]?.stringValue,
                schema: dynamic(value, name: name + "_" + key), isOptional: !required.contains(key)
            )
        }
        return DynamicGenerationSchema(name: name, description: schema["description"]?.stringValue, properties: properties)
    }
}
#endif

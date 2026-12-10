import XCTest
@testable import Finance

@MainActor
final class AssistantProviderTests: XCTestCase {
    private let request = ConversationRequest(
        instructions: "Be brief.", history: [ConversationTurn(speaker: .owner, text: "Hi")], message: "Echo hello"
    )

    func testClaudeCallsAToolAndGetsItsResultBackWithItsOwnTurnUnchanged() async throws {
        let toolTurn: JSONValue = [
            ["type": "thinking", "thinking": "", "signature": "sig"],
            ["type": "tool_use", "id": "toolu_1", "name": "echo", "input": ["text": "hello"]],
        ]
        let transport = ScriptedTransport([
            .success(["stop_reason": "tool_use", "content": toolTurn]),
            .success(["stop_reason": "end_turn", "content": [["type": "text", "text": "hello"]]]),
        ])
        let client = AnthropicClient(apiKey: "test-key", model: "claude-opus-5-5", transport: transport)
        let answer = try await client.converse(request, tools: toolBox(SampleTools()))

        XCTAssertEqual(answer, "hello")
        let second = try XCTUnwrap(transport.bodies.last?["messages"]?.arrayValue)
        XCTAssertEqual(second.count, 4, "history, message, assistant turn, tool results")
        XCTAssertEqual(second[2]["content"], toolTurn, "thinking blocks go back unchanged")
        XCTAssertEqual(second[3]["content"]?.arrayValue?.first?["tool_use_id"], "toolu_1")
        XCTAssertEqual(second[3]["content"]?.arrayValue?.first?["content"], "echo:hello")
        XCTAssertEqual(transport.bodies.first?["tools"]?.arrayValue?.count, 2)
        XCTAssertEqual(transport.bodies.first?["fallbacks"], "default")
        XCTAssertEqual(transport.headers.first?["anthropic-version"], AnthropicClient.apiVersion)
    }

    func testOnlyModelsThatTakeFallbacksAndEffortGetThem() {
        let older = AnthropicClient(apiKey: "k", model: "claude-haiku-4-5").requestBody(system: "", messages: [], tools: [])
        XCTAssertNil(older["fallbacks"])
        XCTAssertNil(older["output_config"])
        XCTAssertNil(older["tools"], "no tools, no tools field")
        let current = AnthropicClient(apiKey: "k", model: "claude-sonnet-5-5").requestBody(system: "", messages: [], tools: [])
        XCTAssertEqual(current["output_config"], ["effort": "medium"])
    }

    func testARefusalIsAnError() async {
        let transport = ScriptedTransport([.success(["stop_reason": "refusal", "content": [], "stop_details": ["explanation": "no"]])])
        let client = AnthropicClient(apiKey: "k", model: "claude-opus-5-5", transport: transport)
        await assertThrows(AssistantError.refused("no")) { try await client.complete(instructions: "", prompt: "x") }
    }

    func testOpenAIStyleProvidersCallToolsAndDropReasoningText() async throws {
        let call: JSONValue = ["id": "call_1", "type": "function", "function": ["name": "echo", "arguments": #"{"text":"hi"}"#]]
        let transport = ScriptedTransport([
            .success(["choices": [["message": ["role": "assistant", "content": .null, "reasoning_content": "thinking…", "tool_calls": [call]]]]]),
            .success(["choices": [["message": ["role": "assistant", "content": "hi"]]]]),
        ])
        let client = OpenAICompatibleClient(apiKey: "k", model: "deepseek-chat", baseURL: "https://api.deepseek.com/v1", transport: transport)
        let answer = try await client.converse(request, tools: toolBox(SampleTools()))

        XCTAssertEqual(answer, "hi")
        let messages = try XCTUnwrap(transport.bodies.last?["messages"]?.arrayValue)
        XCTAssertEqual(messages.first?["role"], "system")
        XCTAssertNil(messages[3]["reasoning_content"])
        XCTAssertEqual(messages[4], ["role": "tool", "tool_call_id": "call_1", "content": "echo:hi"])
        XCTAssertEqual(transport.headers.first?["Authorization"], "Bearer k")
    }

    func testTheNextModelAnswersWhenOneRunsOutButNotWhenTheRequestIsWrong() async throws {
        let exhausted = RankedClient(name: "A", client: FixedClient(outcome: .failure(.provider(status: 429, message: "quota"))))
        let missingKey = RankedClient(name: "B", client: FixedClient(outcome: .failure(.notConfigured("no key"))))
        let working = RankedClient(name: "C", client: FixedClient(outcome: .success("done")))
        let answer = try await PriorityClient(ranked: [exhausted, missingKey, working]).complete(instructions: "", prompt: "")
        XCTAssertEqual(answer.text, "done")
        XCTAssertEqual(answer.answeredBy, "C")
        XCTAssertEqual(answer.skipped.count, 2)

        let badRequest = RankedClient(name: "A", client: FixedClient(outcome: .failure(.provider(status: 400, message: "bad"))))
        await assertThrows(AssistantError.provider(status: 400, message: "bad")) {
            _ = try await PriorityClient(ranked: [badRequest, working]).complete(instructions: "", prompt: "")
        }
        XCTAssertTrue(PriorityClient.shouldTryNext(after: URLError(.notConnectedToInternet)))
        XCTAssertTrue(PriorityClient.shouldTryNext(after: AssistantError.contextTooLong))
        XCTAssertTrue(PriorityClient.shouldTryNext(after: AssistantError.unsupportedLanguage))
        XCTAssertEqual(AppleLanguages.dominantLanguage(of: "Bulan ini pengeluaran saya paling banyak untuk apa saja ya?"), "id")
        let overflow: JSONValue = ["error": ["message": "prompt is too long: 250000 tokens > 200000 maximum"]]
        XCTAssertEqual(URLSessionJSONTransport.failure(status: 400, reply: overflow), .contextTooLong)
        XCTAssertEqual(URLSessionJSONTransport.failure(status: 400, reply: ["error": ["message": "bad"]]), .provider(status: 400, message: "bad"))
    }

    func testChangingToolsWaitForTheOwner() async {
        let source = SampleTools()
        let box = toolBox(source)
        async let denied = box.call(name: "erase", arguments: [:])
        await waitForApproval(in: box)
        XCTAssertEqual(box.pendingApproval?.tool.name, "erase")
        box.answer(.denied)
        let deniedResult = await denied
        XCTAssertTrue(deniedResult.isError)
        XCTAssertTrue(source.calls.isEmpty)

        async let allowed = box.call(name: "erase", arguments: [:])
        await waitForApproval(in: box)
        box.answer(.always)
        _ = await allowed
        let again = await box.call(name: "erase", arguments: [:])
        XCTAssertFalse(again.isError, "always allowed: no second question")
        XCTAssertEqual(source.calls, ["erase", "erase"])
    }

    func testOnDeviceModelGetsRecentTurnsAsText() {
        let prompt = AppleIntelligenceClient.prompt(for: request)
        XCTAssertEqual(prompt, "Conversation so far:\nOwner: Hi\n\nOwner: Echo hello")
    }

    /// The call runs concurrently: answer only once its question is showing.
    private func waitForApproval(in box: ToolBox) async {
        for _ in 0..<1000 where box.pendingApproval == nil {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    private func toolBox(_ source: SampleTools) -> ToolBox {
        let box = ToolBox()
        box.use([source], preapproved: [])
        return box
    }

    private func assertThrows<T>(_ expected: AssistantError, _ body: () async throws -> T) async {
        do {
            _ = try await body()
            XCTFail("expected \(expected)")
        } catch {
            XCTAssertEqual(error as? AssistantError, expected)
        }
    }
}

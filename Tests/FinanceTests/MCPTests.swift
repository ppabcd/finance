import XCTest
@testable import Finance

final class MCPTests: XCTestCase {
    func testConnectsListsEveryPageAndCallsATool() async throws {
        let transport = ScriptedMCPTransport([
            "initialize": ["protocolVersion": "2025-06-18", "capabilities": [:]],
            "tools/list": [
                "tools": [
                    ["name": "search", "description": "Search", "inputSchema": ["type": "object"], "annotations": ["readOnlyHint": true]],
                    ["name": "create_issue", "inputSchema": ["type": "object"]],
                ],
            ],
            "tools/call": ["content": [["type": "text", "text": "found 3"], ["type": "image", "data": "…"]]],
        ])
        let connection = MCPConnection(transport: transport)
        try await connection.initialize()
        let tools = try await connection.listTools()
        let result = try await connection.callTool("search", arguments: ["q": "x"])

        XCTAssertEqual(transport.methods, ["initialize", "notifications/initialized", "tools/list", "tools/call"])
        XCTAssertEqual(tools.map(\.name), ["search", "create_issue"])
        XCTAssertEqual(tools.map(\.isReadOnly), [true, false], "no hint means it may change things")
        XCTAssertEqual(result, ToolResult(text: "found 3\n[image omitted]", isError: false))
    }

    func testAServerErrorIsThrown() {
        XCTAssertThrowsError(try JSONRPC.result(of: ["jsonrpc": "2.0", "id": 1, "error": ["code": -32602, "message": "bad params"]])) {
            XCTAssertEqual($0 as? MCPError, .server("bad params"))
        }
    }

    func testEventStreamRepliesAreRead() {
        let body = Data("event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{}}\n\n".utf8)
        let messages = MCPHTTPTransport.messages(in: body, contentType: "text/event-stream")
        XCTAssertEqual(messages.first.flatMap(JSONRPC.id(of:)), "2")
        XCTAssertEqual(MCPHTTPTransport.messages(in: Data(#"{"id":"a"}"#.utf8), contentType: "application/json").count, 1)
    }

    func testToolNamesSuitEveryProvider() {
        XCTAssertEqual(ToolName.forMCP(server: "My GitHub", tool: "issues.create"), "mcp_My_GitHub_issues_create")
        XCTAssertEqual(ToolName.forMCP(server: String(repeating: "s", count: 80), tool: "t").count, 64)
    }

    func testAMissingCommandIsReportedNotLaunched() {
        XCTAssertThrowsError(try MCPStdioTransport(config: MCPServerConfig(name: "empty"))) {
            XCTAssertEqual($0 as? MCPError, .launchFailed("no command given."))
        }
    }

    func testA401SaysWhetherTheTokenWasRefusedOrASignInIsWanted() {
        let typedToken = MCPError.unauthorized(sentToken: true, challenge: "Bearer")
        XCTAssertTrue(typedToken.localizedDescription.contains("refused the token"))
        XCTAssertFalse(typedToken.wantsSignIn)
        let signIn = MCPError.unauthorized(sentToken: false, challenge: #"Bearer resource_metadata="https://x.example/.well-known/oauth-protected-resource""#)
        XCTAssertTrue(signIn.wantsSignIn)
        XCTAssertEqual(signIn.challenge.flatMap(OAuthDiscovery.resourceMetadataURL(in:))?.host(), "x.example")
    }

    func testPlainHTTPToARemoteServerIsRefused() {
        XCTAssertThrowsError(try MCPHTTPTransport(config: MCPServerConfig(transport: .http, url: "http://example.com/mcp")))
    }
}

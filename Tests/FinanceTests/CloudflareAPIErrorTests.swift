import XCTest
@testable import Finance

final class CloudflareAPIErrorTests: XCTestCase {
    private let zoneID = String(repeating: "a", count: 32)

    func testAMissingPermissionIsNotADeadToken() {
        let error = CloudflareAPIError(statusCode: 403, messages: ["Invalid access token"], codes: [9109])
        XCTAssertTrue(error.isMissingPermission)
        XCTAssertFalse(error.isRefusedToken)
        XCTAssertTrue(error.localizedDescription.contains("lacks a permission"))
    }

    func testAWrongOrExpiredTokenIsRefused() {
        XCTAssertTrue(CloudflareAPIError(statusCode: 400, messages: ["Invalid API Token"], codes: [1000]).isRefusedToken)
        XCTAssertTrue(CloudflareAPIError(statusCode: 401, messages: []).isRefusedToken)
        XCTAssertFalse(CloudflareAPIError(statusCode: 404, messages: ["Not found"], codes: [7003]).isRefusedToken)
    }

    func testTheFailingCallIsNamedWithoutIDsOrQuery() {
        let request = CloudflareRequest(path: "/zones/\(zoneID)/email/routing?page=1")
        XCTAssertEqual(CloudflareAPI.endpointLabel(for: request), "GET /zones/…/email/routing")
        let error = CloudflareAPIError(statusCode: 403, messages: ["Invalid access token"], codes: [9109], endpoint: "GET /zones/…/email/routing")
        XCTAssertTrue(error.localizedDescription.hasPrefix("Cloudflare: Invalid access token (code 9109) at GET /zones/…/email/routing."))
    }
}

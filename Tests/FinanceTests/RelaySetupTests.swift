import XCTest
@testable import Finance

final class RelaySetupTests: XCTestCase {
    func testWorkerMetadataUsesCloudflareFieldNames() throws {
        let metadata = WorkerMetadata(
            bindings: [.init(type: "durable_object_namespace", name: "INBOX", className: "ReceiptInbox")],
            migrations: .init(newTag: "v1", newSqliteClasses: ["ReceiptInbox"])
        )
        let json = String(decoding: try CloudflareAPI.encoder.encode(metadata), as: UTF8.self)
        for field in ["\"main_module\":\"index.js\"", "\"compatibility_date\"", "\"class_name\":\"ReceiptInbox\"",
                      "\"new_tag\":\"v1\"", "\"new_sqlite_classes\":[\"ReceiptInbox\"]"] {
            XCTAssertTrue(json.contains(field), "missing \(field) in \(json)")
        }
        XCTAssertFalse(json.contains("\"text\""), "unset optional fields must be omitted")
    }

    func testMultipartFormWrapsEveryPart() {
        var form = MultipartForm()
        form.parts.append(.init(name: "index.js", filename: "index.js", contentType: "application/javascript+module",
                                body: Data("export default {}".utf8)))
        let body = String(decoding: form.encoded(), as: UTF8.self)
        XCTAssertTrue(body.contains("Content-Disposition: form-data; name=\"index.js\"; filename=\"index.js\""))
        XCTAssertTrue(body.hasSuffix("--\(form.boundary)--\r\n"))
    }

    func testSetupRequestIsNormalized() throws {
        let request = RelaySetupRequest(
            domain: " Example.COM ", mailboxName: "Transaction",
            allowedSenders: [" Alex@Gmail.com", "alex@gmail.com", "work@example.co.id"]
        )
        let validated = try request.validated()
        XCTAssertEqual(validated.relayAddress, "transaction@example.com")
        XCTAssertEqual(validated.allowedSenders, ["alex@gmail.com", "work@example.co.id"])
    }

    func testSetupRequestRejectsPathInjectionInDomain() {
        let request = RelaySetupRequest(domain: "example.com/../accounts", allowedSenders: ["a@b.co"])
        XCTAssertThrowsError(try request.validated())
    }

    func testSenderListRejectsBadAddressesAndEmptyLists() {
        XCTAssertThrowsError(try SenderList.validated(["a@b.co,c@d.co"]))
        XCTAssertThrowsError(try SenderList.validated(["not an address"]))
        XCTAssertThrowsError(try RelaySetupRequest(domain: "example.com").validated())
        XCTAssertThrowsError(try SenderList.validated((0...SenderList.maximumCount).map { "u\($0)@x.co" }))
    }

    func testTokenPromptAsksOnlyForTheRelayPermissionsOnOneZone() {
        let prompt = CloudflareTokenGuide.agentPrompt(for: .init(domain: " Example.COM "))
        XCTAssertTrue(prompt.contains("Specific zone → example.com"))
        XCTAssertTrue(CloudflareTokenGuide.relayPermissions.allSatisfy { prompt.contains($0.line) })
        XCTAssertFalse(prompt.contains("R2"))
        XCTAssertEqual(CloudflareTokenGuide.relayPermissions.count, 4)
        XCTAssertTrue(CloudflareTokenGuide.agentPrompt(for: .init(domain: "")).contains("[YOUR DOMAIN]"))
    }

    func testSetupChoicesNeedAToken() {
        var choices = CloudflareSetupChoices()
        choices.relay = RelaySetupRequest(domain: "example.com", allowedSenders: ["a@gmail.com"])
        XCTAssertThrowsError(try choices.validated())
        choices.apiToken = " token "
        XCTAssertEqual(try choices.validated().relay?.relayAddress, "transaction@example.com")
    }

    func testGmailFilterFileForwardsTheChosenBanksToTheRelay() throws {
        let filter = TransactionSources.gmailFilter(senders: ["a@bank.example", "b@bank.example"], address: "transaction@example.com")
        let xml = GmailFilterFile.contents(for: filter)
        XCTAssertTrue(xml.contains("<apps:property name='forwardTo' value='transaction@example.com'/>"))
        XCTAssertTrue(xml.contains("value='from:(a@bank.example OR b@bank.example)'"))
        let parsed = XMLParser(data: Data(xml.utf8))
        XCTAssertTrue(parsed.parse(), "must be well-formed XML")
    }

    func testDeviceTokenHashMatchesWorkerFormat() {
        let keys = RelayKeys.generate()
        XCTAssertEqual(keys.deviceTokenHash.count, 64)
        XCTAssertNotEqual(keys.deviceTokenHash, keys.deviceToken)
        XCTAssertEqual(Data(base64Encoded: keys.publicKeyBase64)?.count, 32)
    }
}

final class RelayUpdateChoicesTests: XCTestCase {
    func testUpdatingAnExistingRelayNeedsOnlyTheToken() throws {
        var choices = CloudflareSetupChoices()
        choices.apiToken = " token "
        choices.configuredRelayDomain = "example.com"
        let setup = try choices.validated()
        XCTAssertTrue(choices.updatesRelay)
        XCTAssertNil(setup.relay)
        XCTAssertEqual(choices.scope.domain, "example.com")
        XCTAssertEqual(setup.steps, [.findZone, .deployWorker])
    }

    func testStartingOverAsksForEverythingAgain() {
        var choices = CloudflareSetupChoices()
        choices.apiToken = "token"
        choices.configuredRelayDomain = "example.com"
        choices.startsOver = true
        XCTAssertFalse(choices.updatesRelay)
        XCTAssertThrowsError(try choices.validated())
    }

    func testWorkerFingerprintFollowsTheCode() {
        let modules = [WorkerModule(filename: "index.js", source: Data("a".utf8))]
        let changed = [WorkerModule(filename: "index.js", source: Data("b".utf8))]
        XCTAssertEqual(RelayWorkerVersion.fingerprint(of: modules), RelayWorkerVersion.fingerprint(of: modules))
        XCTAssertNotEqual(RelayWorkerVersion.fingerprint(of: modules), RelayWorkerVersion.fingerprint(of: changed))
    }
}

final class KeptTokenChoicesTests: XCTestCase {
    func testKeptTokenLastsADay() {
        XCTAssertEqual(KeptCloudflareToken.lifetime, 86_400)
    }
}

import CryptoKit
import XCTest
@testable import Finance

final class SyncCipherTests: XCTestCase {
    /// The sync key 00 01 02 ... 1f; Android must derive the same ids from it.
    private static let fixedKey = SymmetricKey(data: Data(0..<32))

    func testRecordIDsMatchTheFixedVector() {
        let cipher = SyncCipher(syncKey: Self.fixedKey)
        XCTAssertEqual(cipher.recordID(forName: "entry:delivery-1"), "a1d011f97c1a5857d0b886c6c8f14a4c43c25358a256714c6360224c10f40777")
        XCTAssertEqual(cipher.recordID(forName: "accounts"), "faeaec40525d433aa7330d8c697ace869fd091b8c4bab59833af81bb7e09c1ea")
        XCTAssertEqual(cipher.recordID(forName: "categories"), "cee7eebac880140934166e4d120874ad303705380281f5bca506457f180a769b")
    }

    func testRecordsSurviveSealingAndOpening() throws {
        let cipher = SyncCipher(syncKey: SymmetricKey(size: .bits256))
        let records: [SyncRecord] = [
            .entry(SyncSamples.entry("d1", category: "Food & Drink")),
            .accounts([OwnAccount.named("REZA")]),
            .categories(["Food", "Rent"]),
        ]
        for record in records {
            let sealed = try cipher.seal(record)
            XCTAssertEqual(sealed.id, cipher.recordID(forName: record.name))
            XCTAssertNil(sealed.value.range(of: "Food"), "values are ciphertext")
            XCTAssertEqual(try cipher.open(sealed.value, id: sealed.id), record)
        }
    }

    func testARecordCannotBeOpenedUnderAnotherID() throws {
        let cipher = SyncCipher(syncKey: SymmetricKey(size: .bits256))
        let sealed = try cipher.seal(.entry(SyncSamples.entry("d1")))
        let otherID = cipher.recordID(forName: "entry:d2")
        XCTAssertThrowsError(try cipher.open(sealed.value, id: otherID)) { XCTAssertEqual($0 as? SyncError, .unreadableRecord) }
    }

    func testAnotherSyncKeyCannotOpenARecord() throws {
        let sealed = try SyncCipher(syncKey: SymmetricKey(size: .bits256)).seal(.categories(["Food"]))
        XCTAssertThrowsError(try SyncCipher(syncKey: SymmetricKey(size: .bits256)).open(sealed.value, id: sealed.id))
    }

    func testTheSealedPlaintextIsRawDeflatedNameAndBody() throws {
        let plain = try JSONEncoder().encode(SyncRecord.categories(["Food"]))
        let object = try JSONSerialization.jsonObject(with: plain) as? [String: Any]
        XCTAssertEqual(object?["name"] as? String, "categories")
        XCTAssertEqual(object?["body"] as? [String], ["Food"])
        XCTAssertEqual(try SyncCompression.inflate(SyncCompression.deflate(plain)), plain)
    }

    func testPairingCodesSurviveTheQRText() throws {
        let config = RelayConfig(
            workerURL: URL(string: "https://relay.example.workers.dev")!, deviceToken: "secret",
            privateKeyRaw: Data(repeating: 7, count: 32), relayAddress: "transaction@example.com"
        )
        let payload = PairingPayload(config: config, code: "one-time-code", syncKey: Self.fixedKey)
        XCTAssertTrue(payload.text.hasPrefix("finance-pair:"))
        XCTAssertNil(payload.text.dropFirst("finance-pair:".count).first { "+/=".contains($0) }, "base64url without padding")
        let scanned = try PairingPayload(scanned: payload.text)
        XCTAssertEqual(scanned, payload)
        XCTAssertEqual(scanned.syncKeyBytes, Data(0..<32))
        XCTAssertFalse(payload.text.contains("secret"), "a device token is never shared")
        XCTAssertThrowsError(try PairingPayload(scanned: "finance-pair:bm90IGpzb24")) {
            XCTAssertEqual($0 as? SyncError, .invalidPairingCode)
        }
        XCTAssertThrowsError(try PairingPayload(scanned: "https://example.com"))
    }

    func testANewDeviceSendsOnlyItsTokenHash() {
        XCTAssertEqual(DevicePairing.sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let token = DevicePairing.newDeviceToken()
        XCTAssertEqual(Data(base64URLEncoded: token)?.count, 32)
        XCTAssertNotEqual(token, DevicePairing.newDeviceToken())
    }

    func testRelayMessagesAreSortedByKindFirst() {
        XCTAssertEqual(RelayMessageKind(message: Data(#"{"kind":"sync","latest":4}"#.utf8)), .sync)
        XCTAssertEqual(RelayMessageKind(message: Data(#"{"kind":"transaction","id":"x"}"#.utf8)), .delivery)
        XCTAssertEqual(RelayMessageKind(message: Data(#"{"kind":"something-new"}"#.utf8)), .unknown)
        XCTAssertEqual(RelayMessageKind(message: Data("not json".utf8)), .unknown)
    }

    func testDeletionsAreSentAsExplicitNulls() throws {
        let encoded = try JSONEncoder().encode(SyncChange(id: "a", base: 3, value: nil))
        XCTAssertTrue(String(decoding: encoded, as: UTF8.self).contains(#""value":null"#))
    }
}

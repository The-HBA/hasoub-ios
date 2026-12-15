import XCTest
@testable import HasoubCore

final class SHA256Tests: XCTestCase {
    func testKnownVectors() {
        XCTAssertEqual(SHA256.hex([]), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256.hex(Array("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            SHA256.hex(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(SHA256.hex([UInt8](repeating: 0x61, count: 1_000)),
                       "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }
}

final class PhoneKeyTests: XCTestCase {
    func testKeyIsExactBytes() {
        let a = PhoneKey.make(sender: "BANK", body: "Purchase 10.00 SAR")
        XCTAssertEqual(a, SHA256.hex(Array("BANK\u{1F}Purchase 10.00 SAR".utf8)))
        XCTAssertNotEqual(a, PhoneKey.make(sender: "BANK", body: "Purchase 10.00 SAR "))
        XCTAssertNotEqual(a, PhoneKey.make(sender: "BANK ", body: "Purchase 10.00 SAR"))
        XCTAssertNotEqual(PhoneKey.make(sender: "AB", body: "C"), PhoneKey.make(sender: "A", body: "BC"))
    }

    func testArabicAndCRLF() {
        let body = "شراء بمبلغ 25.50 ريال\r\nلدى متجر"
        XCTAssertEqual(PhoneKey.make(sender: "بنك", body: body),
                       SHA256.hex(Array("بنك".utf8) + [0x1F] + Array(body.utf8)))
        XCTAssertNotEqual(PhoneKey.make(sender: "بنك", body: body),
                          PhoneKey.make(sender: "بنك", body: body.replacingOccurrences(of: "\r\n", with: "\n")))
    }
}

final class PairingTests: XCTestCase {
    func testParsesVersion1() throws {
        let p = try PairingParser.parse(#"{"v":1,"url":"https://hasoub.example.com/ingest","token":"t0k","headers":{"P-Access-Token":"abc"}}"#)
        XCTAssertEqual(p.url.absoluteString, "https://hasoub.example.com/ingest")
        XCTAssertEqual(p.token, "t0k")
        XCTAssertEqual(p.headers, ["P-Access-Token": "abc"])
        XCTAssertEqual(p.host, "hasoub.example.com")
    }

    func testRejects() {
        XCTAssertThrowsError(try PairingParser.parse("hello")) { XCTAssertEqual($0 as? PairingError, .notJSON) }
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":2,"url":"https://a.example/ingest","token":"t"}"#)) {
            XCTAssertEqual($0 as? PairingError, .unsupportedVersion(2))
        }
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"https://a.example/ingest"}"#)) {
            XCTAssertEqual($0 as? PairingError, .missingField("token"))
        }
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"http://a.example/ingest","token":"t"}"#)) {
            XCTAssertEqual($0 as? PairingError, .insecureURL)
        }
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"ftp://a.example/ingest","token":"t"}"#)) {
            XCTAssertEqual($0 as? PairingError, .badURL)
        }
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"https://a.example/ingest","token":"t","headers":{"X-Auth-Token":"x"}}"#)) {
            XCTAssertEqual($0 as? PairingError, .reservedHeader("X-Auth-Token"))
        }
    }

    func testPlainHttpOnlyOnLocalNetwork() throws {
        XCTAssertNoThrow(try PairingParser.parse(#"{"v":1,"url":"http://192.168.1.20:8080/ingest","token":"t"}"#))
        XCTAssertNoThrow(try PairingParser.parse(#"{"v":1,"url":"http://hasoub.local/ingest","token":"t"}"#))
        XCTAssertNoThrow(try PairingParser.parse(#"{"v":1,"url":"http://100.80.1.2/ingest","token":"t"}"#))
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"http://8.8.8.8/ingest","token":"t"}"#))
        for host in ["10.0.0.1.evil.com", "1.2.3.4.5", "192.168.1.256", "010.0.0.1", "+10.0.0.1", "10..0.1"] {
            XCTAssertFalse(PairingParser.isLocal(host), host)
            XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"http://\#(host)/ingest","token":"t"}"#), host)
        }
    }

    func testAddressAndHeaderChecks() {
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"https://a.example/","token":"t"}"#)) {
            XCTAssertEqual($0 as? PairingError, .notIngestPath)
        }
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"https://u:p@a.example/ingest","token":"t"}"#)) {
            XCTAssertEqual($0 as? PairingError, .badURL)
        }
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"https://a.example/ingest","token":"t","headers":{"P-Token":5}}"#)) {
            XCTAssertEqual($0 as? PairingError, .badHeader("P-Token"))
        }
        XCTAssertThrowsError(try PairingParser.parse(#"{"v":1,"url":"https://a.example/ingest","token":"t","headers":{"P-Token":"a\nb"}}"#))
        XCTAssertNoThrow(try PairingParser.parse(#"{"v":1,"url":"https://a.example/hasoub/ingest","token":"t"}"#))
    }
}

final class QueueTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func msg(_ body: String, date: String? = nil) -> CapturedMessage {
        CapturedMessage(sender: "BANK", body: body, date: date, capturedAt: t0)
    }

    func testDedupeAndDelivery() {
        var q = CaptureQueue()
        XCTAssertEqual(q.add(msg("one", date: "2026-12-01T10:00:00Z")), .queued)
        XCTAssertEqual(q.add(msg("one")), .alreadyQueued)
        XCTAssertEqual(q.add(msg("  ")), .empty)
        XCTAssertEqual(q.add(msg("two", date: "2026-12-02T10:00:00Z")), .queued)
        let batch = q.nextBatch()
        XCTAssertEqual(batch.map(\.body), ["one", "two"])
        q.markDelivered(batch, at: t0)
        XCTAssertTrue(q.waiting.isEmpty)
        XCTAssertEqual(q.lastSentMessageDate, "2026-12-02T10:00:00Z")
        XCTAssertEqual(q.add(msg("one")), .alreadySent, "a replayed message is never sent twice")
    }

    func testSentKeysExpireAfter14Days() {
        var q = CaptureQueue()
        q.add(msg("one"))
        q.markDelivered(q.nextBatch(), at: t0)
        q.prune(now: t0.addingTimeInterval(13 * 86_400))
        XCTAssertEqual(q.add(msg("one")), .alreadySent)
        q.prune(now: t0.addingTimeInterval(15 * 86_400))
        XCTAssertEqual(q.add(msg("one")), .queued)
    }

    func testBatchIsCapped() {
        var q = CaptureQueue()
        for i in 0..<(CaptureQueue.maxBatch + 5) { q.add(msg("m\(i)")) }
        XCTAssertEqual(q.nextBatch().count, CaptureQueue.maxBatch)
    }

    func testCodableRoundTrip() throws {
        var q = CaptureQueue()
        q.add(msg("one"))
        let data = try JSONEncoder().encode(q)
        XCTAssertEqual(try JSONDecoder().decode(CaptureQueue.self, from: data), q)
    }
}

final class IngestTests: XCTestCase {
    func testRequestShape() throws {
        let pairing = Pairing(url: URL(string: "https://hasoub.example.com/ingest")!, token: "tok", headers: ["P-Access-Token": "p"])
        let m = CapturedMessage(sender: "BANK", body: "Purchase 1.00", date: "2026-12-01T10:00:00Z", capturedAt: Date())
        let r = try IngestRequest.make(pairing: pairing, batch: [m])
        XCTAssertEqual(r.headers["X-Auth-Token"], "tok")
        XCTAssertEqual(r.headers["P-Access-Token"], "p")
        XCTAssertEqual(r.headers["Content-Type"], "application/json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: r.body) as? [String: Any])
        let items = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0]["sender"] as? String, "BANK")
        XCTAssertEqual(items[0]["body"] as? String, "Purchase 1.00")
        XCTAssertEqual(items[0]["date"] as? String, "2026-12-01T10:00:00Z")
    }

    func testOutcome() {
        XCTAssertEqual(IngestOutcome.from(status: 200, body: Data(#"{"received":2,"results":[],"stored":1,"invalid":1}"#.utf8), sent: 2),
                       .delivered(stored: 1, invalid: 1))
        if case .retry = IngestOutcome.from(status: 401, body: nil, sent: 1) {} else { XCTFail("401 must retry") }
        if case .retry = IngestOutcome.from(status: 503, body: nil, sent: 1) {} else { XCTFail("503 must retry") }
        if case .retry = IngestOutcome.from(status: 302, body: nil, sent: 1) {} else { XCTFail("a redirect must retry") }
    }

    func testA200ThatIsNotHasoubNeverClearsTheQueue() {
        let html = Data("<html><body>Sign in to the network</body></html>".utf8)
        if case .retry = IngestOutcome.from(status: 200, body: html, sent: 3) {} else { XCTFail("HTML 200 must retry") }
        if case .retry = IngestOutcome.from(status: 200, body: nil, sent: 3) {} else { XCTFail("empty 200 must retry") }
        let short = Data(#"{"received":2,"results":[],"stored":2,"invalid":0}"#.utf8)
        if case .retry = IngestOutcome.from(status: 200, body: short, sent: 3) {} else { XCTFail("a count mismatch must retry") }
    }
}

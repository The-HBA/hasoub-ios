import XCTest
@testable import HasoubCore

/// A stand-in for hasoub's three upload addresses, with the rules of app/routes/ingest.py.
private final class FakeHasoub: @unchecked Sendable {
    var parts: [Int: Int] = [:]
    var complete = false
    var calls: [(path: String, body: [String: Any])] = []
    var fail: [String: Int] = [:]       // path ending -> status
    var body: Data?
    var offlineAfter: Int?
    var forgetPart: Int?

    func send(_ request: IngestRequest) throws -> (Int, Data?) {
        if let offlineAfter, calls.count >= offlineAfter { throw URLError(.notConnectedToInternet) }
        let json = try JSONSerialization.jsonObject(with: request.body) as! [String: Any]
        let path = request.url.lastPathComponent
        calls.append((path, json))
        if let status = fail[path] { return (status, body) }
        let answer: [String: Any]
        switch path {
        case "begin":
            answer = ["id": json["id"]!, "have_parts": parts.keys.sorted(), "complete": complete]
        case "part":
            let n = json["part"] as! Int
            parts[n] = (json["messages"] as! [Any]).count
            answer = ["part": n, "messages": parts.values.reduce(0, +)]
        default:
            if let n = forgetPart { parts[n] = nil; forgetPart = nil }
            let missing = (0..<(json["parts"] as! Int)).filter { parts[$0] == nil }
            if !missing.isEmpty {
                return (409, try JSONSerialization.data(withJSONObject: ["detail": ["message": "x", "missing": missing]]))
            }
            complete = true
            answer = ["complete": true, "messages": parts.values.reduce(0, +)]
        }
        return (200, try JSONSerialization.data(withJSONObject: answer))
    }

    var paths: [String] { calls.map(\.path) }
}

final class UploadTests: XCTestCase {
    private let pairing = Pairing(url: URL(string: "https://example.org/x/ingest")!, token: "tok",
                                  headers: ["CF-Access-Client-Id": "id"])
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func messages(_ n: Int, text: String = "hello") -> [ExportMessage] {
        (0..<n).map { ExportMessage(date: t0.addingTimeInterval(Double($0)), chat: $0 % 3 == 0 ? "a" : "b",
                                    text: "\(text) \($0)") }
    }

    private func upload(_ messages: [ExportMessage], _ fake: FakeHasoub,
                        progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> Int {
        try await Uploader(pairing: pairing) { try fake.send($0) }
            .upload(UploadPlan(messages: messages), progress: progress)
    }

    private func failure(_ fake: FakeHasoub, _ n: Int = 3) async -> UploadFailure? {
        do { _ = try await upload(messages(n), fake); return nil }
        catch { return error as? UploadFailure }
    }

    func testPartsAreSmallCompleteAndAlwaysTheSame() {
        let list = messages(1234)
        let plan = UploadPlan(messages: list)
        XCTAssertEqual(plan.parts.map(\.count), [500, 500, 234])
        XCTAssertEqual(plan.parts.flatMap { $0 }, list)
        XCTAssertEqual(plan.id, UploadPlan(messages: list).id)
        XCTAssertEqual(plan.parts, UploadPlan(messages: list).parts)
        XCTAssertNotEqual(plan.id, UploadPlan(messages: messages(1235)).id)
        XCTAssertTrue((8...100).contains(plan.id.count))
    }

    func testLongMessagesMakeShorterParts() throws {
        let plan = UploadPlan(messages: messages(100, text: String(repeating: "x", count: 10_000)))
        XCTAssertGreaterThan(plan.parts.count, 3)
        XCTAssertEqual(plan.parts.flatMap { $0 }.count, 100)
        for n in plan.parts.indices {
            XCTAssertLessThanOrEqual(try plan.partBody(n).count, UploadPlan.maxBytes + 1000)
        }
    }

    func testAMessageLongerThanTheServerTakesIsCut() {
        let long = ExportMessage(date: t0, chat: String(repeating: "c", count: 2000),
                                 text: String(repeating: "x", count: 100_050))
        let part = UploadPlan(messages: [long]).parts[0][0]
        XCTAssertEqual(part.text.unicodeScalars.count, 100_000)
        XCTAssertEqual(part.chat.unicodeScalars.count, 1024)
    }

    func testTheJSON() throws {
        let plan = UploadPlan(messages: [ExportMessage(date: t0, chat: "بنك", text: "a/b\nc")])
        let part = String(decoding: try plan.partBody(0), as: UTF8.self)
        XCTAssertEqual(part, #"{"id":"\#(plan.id)","messages":[{"chat":"بنك","date":"2023-11-14T22:13:20Z","text":"a/b\nc"}],"part":0}"#)
        let begin = String(decoding: try plan.beginBody(), as: UTF8.self)
        XCTAssertEqual(begin, #"{"chats":["بنك"],"count":1,"first":"2023-11-14T22:13:20Z","id":"\#(plan.id)","last":"2023-11-14T22:13:20Z"}"#)
        XCTAssertEqual(String(decoding: try plan.finishBody(), as: UTF8.self), #"{"id":"\#(plan.id)","parts":1}"#)
    }

    func testSendsEverythingWithThePairingsHeaders() async throws {
        let fake = FakeHasoub()
        let requests = Requests()
        let seen = Seen()
        let sent = try await Uploader(pairing: pairing) { request in
            requests.all.append(request)
            return try fake.send(request)
        }.upload(UploadPlan(messages: messages(1001))) { done, total in seen.add(done, total) }
        XCTAssertEqual(sent, 1001)
        XCTAssertEqual(fake.paths, ["begin", "part", "part", "part", "finish"])
        XCTAssertEqual(seen.all, [0, 500, 1000, 1001])
        XCTAssertEqual(requests.all[0].url.absoluteString, "https://example.org/x/ingest/upload/begin")
        XCTAssertEqual(requests.all[1].headers, ["X-Auth-Token": "tok", "CF-Access-Client-Id": "id",
                                             "Content-Type": "application/json"])
    }

    func testGoingOnSendsOnlyWhatIsMissing() async throws {
        let fake = FakeHasoub()
        fake.offlineAfter = 3       // begin, two parts
        do { _ = try await upload(messages(1600), fake); XCTFail() }
        catch { XCTAssertEqual(error as? UploadFailure, .offline) }
        fake.offlineAfter = nil
        fake.calls = []
        _ = try await upload(messages(1600), fake)
        XCTAssertEqual(fake.paths, ["begin", "part", "part", "finish"])
        XCTAssertEqual(fake.calls.compactMap { $0.body["part"] as? Int }, [2, 3])
    }

    func testAlreadyThere() async throws {
        let fake = FakeHasoub()
        fake.complete = true
        let n = try await upload(messages(3), fake)
        XCTAssertEqual(n, 3)
        XCTAssertEqual(fake.paths, ["begin"])
    }

    func testAPartNamedMissingAtTheEndIsSentAgain() async throws {
        let fake = FakeHasoub()
        fake.forgetPart = 1
        _ = try await upload(messages(1200), fake)
        XCTAssertEqual(fake.paths, ["begin", "part", "part", "part", "finish", "part", "finish"])
    }

    func testEveryAnswerHasItsOwnWords() async {
        let cases: [(String, Int, UploadFailure)] = [
            ("begin", 401, .wrongToken), ("begin", 403, .refused), ("begin", 404, .serverTooOld),
            ("begin", 302, .serverTooOld), ("begin", 405, .serverTooOld), ("begin", 413, .tooLarge),
            ("begin", 429, .tooManyTries), ("begin", 409, .tooManyWaiting), ("begin", 500, .server(500)), ("part", 400, .tooLarge),
            ("part", 413, .tooLarge), ("part", 404, .dropped), ("finish", 404, .dropped),
            ("part", 422, .server(422)), ("finish", 409, .server(409)),
        ]
        for (path, status, expected) in cases {
            let fake = FakeHasoub()
            fake.fail[path] = status
            let found = await failure(fake)
            XCTAssertEqual(found, expected, "\(path) \(status)")
        }
    }

    func testAPageThatAnswers200IsNotHasoub() async {
        let fake = FakeHasoub()
        fake.fail["begin"] = 200
        fake.body = Data("<html>sign in</html>".utf8)
        let found = await failure(fake)
        XCTAssertEqual(found, .notHasoub)
    }

    func testNothingToSendAndTooMuch() async {
        let none = await failure(FakeHasoub(), 0)
        XCTAssertEqual(none, .empty)
        let fake = FakeHasoub()
        do { _ = try await upload(messages(UploadPlan.maxMessages + 1), fake); XCTFail() }
        catch { XCTAssertEqual(error as? UploadFailure, .tooLarge) }
        XCTAssertEqual(fake.calls.count, 0)
    }

    func testCancel() async {
        let fake = FakeHasoub()
        let task = Task { () -> Int in
            try await Uploader(pairing: pairing) { request in
                if request.url.lastPathComponent == "part" { withUnsafeCurrentTask { $0?.cancel() } }
                return try fake.send(request)
            }.upload(UploadPlan(messages: messages(1200))) { _, _ in }
        }
        do { _ = try await task.value; XCTFail() }
        catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(fake.paths, ["begin", "part"])
    }
}

private final class Seen: @unchecked Sendable {
    var all: [Int] = []
    func add(_ done: Int, _ total: Int) { all.append(done) }
}

private final class Requests: @unchecked Sendable {
    var all: [IngestRequest] = []
}

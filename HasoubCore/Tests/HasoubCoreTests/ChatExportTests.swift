import XCTest
@testable import HasoubCore

final class ImportJobTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private let start = Date(timeIntervalSince1970: 1_550_000_000)

    private func names(_ n: Int) -> [String] { Array(repeating: "a", count: n) }

    /// Plays the Shortcut against invented message dates; returns the dates it opened.
    private func play(_ dates: [Date], _ job: inout ImportJob, maxRuns: Int = 5_000) -> (Set<Date>, runs: Int) {
        var opened = Set<Date>(), runs = 0
        let all = dates.sorted()
        var now = job.end
        while runs < maxRuns {
            runs += 1
            now += 30
            let n = job.beginPage(now: now)
            let a = job.pageStart(now: now), b = job.pageEnd(now: now)
            let page = Array(all.filter { $0 > a && $0 < b }.prefix(ImportJob.pageLimit))
            for p in job.positions(page: n, count: page.count, names: page.map { _ in "a" }, now: now) { opened.insert(page[p - 1]) }
            if job.finishPage(n, now: now) != .page { break }
        }
        return (opened, runs)
    }

    func testEveryMessageIsOpenedOverSevenYears() {
        var dates: [Date] = []
        for i in 0..<40_000 { dates.append(start.addingTimeInterval(Double(i) * 5_500 + Double(i % 7))) }
        for i in 0..<3_000 { dates.append(start.addingTimeInterval(900 * day + Double(i) * 10)) }   // a busy day
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(7 * 365 * day))
        let inRange = Set(dates.filter { $0 >= job.start && $0 <= job.end })
        let (opened, runs) = play(dates, &job)
        XCTAssertTrue(job.finished)
        XCTAssertTrue(inRange.isSubset(of: opened))
        XCTAssertEqual(job.overfull, 0)
        XCTAssertEqual(job.percent, 100)
        print("7 years, \(dates.count) messages: \(runs) runs")
        XCTAssertLessThan(runs, 400)
        XCTAssertLessThanOrEqual(runs, 232)      // main needs 211
    }

    func testEmptyHistoryIsQuick() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(7 * 365 * day))
        XCTAssertLessThan(play([], &job).runs, 40)
        XCTAssertTrue(job.finished)
    }

    func testTooManyInOneSecondIsCountedNotLooped() {
        let same = (0..<600).map { start.addingTimeInterval(day + Double($0) / 1_000) }
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(10 * day))
        _ = play(same, &job)
        XCTAssertTrue(job.finished)
        XCTAssertGreaterThan(job.overfull, 0)
    }

    func testBrokenRunIsRepeatedThenStops() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day), lastPage: 0)
        var now = job.end
        XCTAssertEqual(job.beginPage(now: now), 1)
        _ = job.positions(page: 1, count: 11, names: names(11), now: now)
        for n in 2...ImportJob.maxAttempts {
            now += 600
            XCTAssertEqual(job.beginPage(now: now), n)
            XCTAssertEqual(job.pageStart(now: now), start.addingTimeInterval(-1))
        }
        now += 600
        XCTAssertEqual(job.beginPage(now: now), 0)
        XCTAssertTrue(job.stuck)
        XCTAssertFalse(job.running)
        XCTAssertGreaterThan(job.pageStart(now: now), now)
        job.resume()
        XCTAssertGreaterThan(job.beginPage(now: now), 0)
        XCTAssertEqual(job.from, start)
    }

    func testLateRunCannotFinishAnotherRunsPage() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(100 * day))
        let now = job.end
        let a = job.beginPage(now: now)
        _ = job.positions(page: a, count: 11, names: names(11), now: now)
        XCTAssertEqual(job.beginPage(now: now + 60), 0)         // A still works: nobody takes its page
        let b = job.beginPage(now: now + 600)                   // A was quiet too long
        _ = job.positions(page: b, count: 11, names: names(11), now: now + 600)
        XCTAssertEqual(job.finishPage(b), .page)
        let reached = job.from
        let c = job.beginPage(now: now + 601)
        _ = job.positions(page: c, count: 11, names: names(11), now: now + 601)
        XCTAssertEqual(job.finishPage(a), .nothing)
        XCTAssertEqual(job.finishPage(0), .nothing)
        XCTAssertEqual(job.from, reached)
        XCTAssertEqual(job.finishPage(c), .page)
    }

    func testPausedOrOutOfOrderDoesNotMove() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day))
        XCTAssertEqual(job.finishPage(0), .nothing)
        let n = job.beginPage(now: job.end)
        XCTAssertEqual(job.finishPage(n), .nothing)      // no count arrived
        job.pause()
        XCTAssertEqual(job.positions(page: n, count: 3, names: names(3), now: job.end), [])
        job.resume()
        XCTAssertEqual(job.positions(page: n, count: 3, names: names(3), now: job.end), [])
        XCTAssertEqual(job.finishPage(n), .nothing)
        XCTAssertEqual(job.from, start)
    }

    func testUnreadablePageStopsWithoutMoving() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day))
        let n = job.beginPage(now: job.end)
        _ = job.positions(page: n, count: 2, names: names(2), now: job.end)
        job.note(readable: false, now: job.end)
        XCTAssertEqual(job.finishPage(n), .failed)
        XCTAssertFalse(job.running)
        XCTAssertEqual(job.from, start)
    }

    func testOneBadMessageLaterDoesNotBlock() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(100 * day))
        for readable in [true, false] {
            let n = job.beginPage(now: job.end)
            _ = job.positions(page: n, count: 1, names: names(1), now: job.end)
            job.note(readable: readable, now: job.end)
            XCTAssertEqual(job.finishPage(n), .page)
        }
    }

    func testRunOfAnEarlierExportIsRefused() {
        var old = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day), lastPage: 1_000)
        var new = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day), lastPage: 2_000)
        let a = old.beginPage(now: old.end), b = new.beginPage(now: new.end)
        _ = new.positions(page: b, count: 1, names: names(1), now: new.end)
        XCTAssertEqual(new.finishPage(a), .nothing)
        XCTAssertEqual(new.finishPage(b), .done)
    }

    func testOnlyTheChosenChatsAreOpened() {
        func open(_ names: [String], _ count: Int) -> (ImportJob, [Int]) {
            var job = ImportJob(wanted: ["Alpha", "بنك"], start: start, end: start.addingTimeInterval(day))
            let n = job.beginPage(now: job.end)
            let p = job.positions(page: n, count: count, names: names, now: job.end)
            return (job, p)
        }
        XCTAssertEqual(open(["alpha ", "Alpha 2", "\u{2068}Alpha\u{2069}", "", "بنك"], 5).1, [1, 3, 5])
        XCTAssertEqual(open(["x\r\n\nAlpha"], 3).1, [3])
        XCTAssertEqual(open(["Alpha"], 1).1, [1])
        let (dropped, all) = open(["Alpha", "x"], 3)            // one empty name was dropped
        XCTAssertEqual(all, [1, 2, 3])
        XCTAssertEqual(dropped.openedInFull, 1)
        XCTAssertEqual(open(["B", "b\u{200F}", "B", ""], 4).0.seen, ["B", "b"])
    }

    func testStateOfVersion030IsKept() throws {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(100 * day))
        for _ in 0..<2 {
            let n = job.beginPage(now: job.end)
            _ = job.positions(page: n, count: 3, names: names(3), now: job.end)
            job.note(readable: true, now: job.end)
            _ = job.finishPage(n)
        }
        job.pause()
        let data = try JSONEncoder().encode(job)
        XCTAssertEqual(try JSONDecoder().decode(ImportJob.self, from: data), job)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["openedInFull", "problem", "seen", "begun"] { old[key] = nil }
        let kept = try JSONDecoder().decode(ImportJob.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(kept.from, job.from)
        XCTAssertEqual(kept.pages, 2)
        XCTAssertTrue(kept.begun)
        XCTAssertFalse(kept.running)
    }

    func testNoNamesAtAllStops() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day))
        let n = job.beginPage(now: job.end)
        XCTAssertEqual(job.positions(page: n, count: 50, names: [], now: job.end), [])
        XCTAssertEqual(job.finishPage(n), .failed)
        XCTAssertEqual(job.problem, .noNames)
        XCTAssertEqual(job.from, start)
        job.resume()
        XCTAssertNil(job.problem)
    }

    func testRanges() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        func d(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
        let now = d("2026-12-30T17:00:00Z")
        func r(_ x: ExportRange, _ a: String = "2026-12-30T17:00:00Z", _ b: String = "2026-12-30T17:00:00Z") -> [Date] {
            let v = x.dates(now: now, calendar: c, from: d(a), to: d(b)); return [v.start, v.end]
        }
        XCTAssertEqual(r(.today), [d("2026-12-30T00:00:00Z"), now])
        XCTAssertEqual(r(.week), [d("2026-12-23T00:00:00Z"), now])
        XCTAssertEqual(r(.month), [d("2026-11-30T00:00:00Z"), now])
        XCTAssertEqual(r(.threeMonths), [d("2026-09-30T00:00:00Z"), now])
        XCTAssertEqual(r(.year), [d("2025-12-30T00:00:00Z"), now])
        XCTAssertEqual(r(.custom, "2020-01-05T10:00:00Z", "2020-02-01T09:00:00Z"), [d("2020-01-05T00:00:00Z"), d("2020-02-01T23:59:59Z")])
        XCTAssertEqual(r(.custom, "2026-12-30T10:00:00Z", "2026-12-01T09:00:00Z"), [d("2026-12-01T00:00:00Z"), now])
    }

    func testMessageText() {
        let m = ImportMessage.parse("{\"chat\":\"Alpha\",\"date\":\"2020-11-04T17:04:05+03:00\",\"body\":\"a\\nb\"}")
        XCTAssertEqual(m, ExportMessage(date: Date(timeIntervalSince1970: 1_604_498_645), chat: "Alpha", text: "a\nb"))
        XCTAssertEqual(ImportMessage.date("٢٠٢٠-١١-٠٤T١٧:٠٤:٠٥+03:00"), m?.date)
        XCTAssertNil(ImportMessage.date("1442-03-18T17:04:05+03:00"))
        XCTAssertNil(ImportMessage.date("4 Nov 2020 at 17:04"))
        XCTAssertNil(ImportMessage.parse("Alpha"))
    }
}

final class ChatExportTests: XCTestCase {
    private var directory: URL!
    private let utc = TimeZone(identifier: "UTC")!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func message(_ t: Double, _ text: String, chat: String = "Alpha") -> ExportMessage {
        ExportMessage(date: Date(timeIntervalSince1970: t), chat: chat, text: text)
    }

    private func text(_ export: ChatExport) async throws -> String {
        try String(contentsOf: try await export.buildFile(timeZone: utc).url, encoding: .utf8)
    }

    func testLayoutOrderAndDuplicates() async throws {
        let export = ChatExport(directory: directory)
        try await export.start(wanted: ["alpha"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        for m in [message(60, "second\nline two"), message(0, "first"), message(60, "second\nline two"),
                  message(120, "first"), message(120.5, "first")] {
            try await export.add(m)
        }
        let built = try await export.buildFile(timeZone: utc)
        XCTAssertEqual(built.summary, ExportSummary(count: 4, first: Date(timeIntervalSince1970: 0),
                                                     last: Date(timeIntervalSince1970: 120.5)))
        XCTAssertEqual(built.url.lastPathComponent, "chat-export.txt")
        let out = try await text(export)
        XCTAssertEqual(out, """
        1970-01-01 00:00:00 | Alpha
        first
        ----------
        1970-01-01 00:01:00 | Alpha
        second
        line two
        ----------
        1970-01-01 00:02:00 | Alpha
        first
        ----------
        1970-01-01 00:02:00 | Alpha
        first
        ----------

        """)
    }

    func testStartAndDeleteEmptyTheExport() async throws {
        let export = ChatExport(directory: directory)
        let early = try await export.add(message(1, "a"))
        XCTAssertEqual(early, .noExport)
        try await export.start(wanted: ["alpha"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        var left = try await export.messages()
        XCTAssertTrue(left.isEmpty)
        try await export.add(message(1, "a"))
        var has = await export.hasMessages()
        XCTAssertTrue(has)
        try await export.delete()
        let late = try await export.add(message(1, "a"))
        XCTAssertEqual(late, .noExport)
        has = await export.hasMessages()
        XCTAssertFalse(has)
        left = try await export.messages()
        XCTAssertTrue(left.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testHandedOverMessagesAndStoredState() async throws {
        let export = ChatExport(directory: directory)
        try await export.start(wanted: ["alpha"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        let json = "{\"chat\":\"Alpha\",\"date\":\"2020-11-04T17:04:05Z\",\"body\":\"a\"}"
        _ = try await export.withJob { job in
            let page = job.beginPage(now: Date())
            _ = job.positions(page: page, count: 1, names: ["alpha"], now: Date())
        }
        let kept = try await export.add(handedOver: json)
        let other = try await export.add(handedOver: json.replacingOccurrences(of: "Alpha", with: "Other"))
        let bad = try await export.add(handedOver: "x")
        XCTAssertEqual([kept, other, bad], [.added, .otherChat, .unreadable])
        _ = try await export.withJob { $0.pause() }
        // A second instance reads what the first wrote.
        let state = try await ChatExport(directory: directory).state()
        XCTAssertEqual(state.saved, 1)
        XCTAssertEqual(state.unreadable, 1)
        XCTAssertEqual(state.job?.running, false)
    }

    func testCutOffLineDoesNotSwallowTheNext() async throws {
        let export = ChatExport(directory: directory)
        try await export.start(wanted: ["alpha"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        try await export.add(message(1, "a"))
        let log = directory.appendingPathComponent("messages.jsonl")
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"cut".utf8))
        try handle.close()
        try await export.add(message(2, "b"))
        let texts = try await export.messages().map(\.text)
        XCTAssertEqual(texts, ["a", "b"])
    }

    func testTensOfThousandsStayFast() async throws {
        let export = ChatExport(directory: directory)
        try await export.start(wanted: ["alpha"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        let began = Date()
        for i in 0..<30_000 {
            try await export.add(message(Double(i), "invented message number \(i)"))
        }
        let summary = try await export.buildFile(timeZone: utc).summary
        XCTAssertEqual(summary.count, 30_000)
        let took = Date().timeIntervalSince(began)
        print("30000 appends and one build: \(took) s")
        XCTAssertLessThan(took, 60)
    }
}

final class ChatListTests: XCTestCase {
    func testScan() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("list-\(UUID().uuidString)/chats.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let list = ChatList(file: file), now = Date()
        var task = try await list.task(now: now)
        XCTAssertEqual(task, "messages")
        try await list.request(now: now)
        task = try await list.task(now: now + 5)
        XCTAssertEqual(task, "chats")
        task = try await list.task(now: now + 700)
        XCTAssertEqual(task, "messages")
        let asked = try await list.content()
        XCTAssertTrue(asked.waiting(now: now + 5))
        XCTAssertFalse(asked.waiting(now: now + 700))
        try await list.receive(["Alpha\nBeta\n\nalpha"], now: now + 9)
        task = try await list.task(now: now + 10)
        XCTAssertEqual(task, "messages")
        let content = try await ChatList(file: file).content()
        XCTAssertEqual(content.names, ["Alpha", "Beta"])
        XCTAssertEqual(content.scannedAt?.timeIntervalSince1970 ?? 0, (now + 9).timeIntervalSince1970, accuracy: 0.01)
    }
}

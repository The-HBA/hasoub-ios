import XCTest
@testable import HasoubCore

final class ImportJobTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private let start = Date(timeIntervalSince1970: 1_550_000_000)

    /// Plays the Shortcut against invented message dates; returns the dates it opened.
    private func play(_ dates: [Date], _ job: inout ImportJob, maxRuns: Int = 5_000) -> (Set<Date>, runs: Int) {
        var opened = Set<Date>(), runs = 0
        let all = dates.sorted()
        while runs < maxRuns {
            runs += 1
            let n = job.beginPage(now: job.end)
            let a = job.pageStart(now: job.end), b = job.pageEnd(now: job.end)
            let page = Array(all.filter { $0 > a && $0 < b }.prefix(ImportJob.pageLimit))
            for p in job.positions(page: n, count: page.count, now: job.end) { opened.insert(page[p - 1]) }
            if job.finishPage(n) != .page { break }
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
        XCTAssertEqual(job.progress, 1)
        print("7 years, \(dates.count) messages: \(runs) runs")
        XCTAssertLessThan(runs, 400)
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
        _ = job.positions(page: 1, count: 10, now: now)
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
        _ = job.positions(page: a, count: 10, now: now)
        XCTAssertEqual(job.beginPage(now: now + 60), 0)         // A still works: nobody takes its page
        let b = job.beginPage(now: now + 600)                   // A was quiet too long
        _ = job.positions(page: b, count: 10, now: now + 600)
        XCTAssertEqual(job.finishPage(b), .page)
        let reached = job.from
        let c = job.beginPage(now: now + 601)
        _ = job.positions(page: c, count: 10, now: now + 601)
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
        XCTAssertEqual(job.positions(page: n, count: 3, now: job.end), [])
        job.resume()
        XCTAssertEqual(job.positions(page: n, count: 3, now: job.end), [])
        XCTAssertEqual(job.finishPage(n), .nothing)
        XCTAssertEqual(job.from, start)
    }

    func testUnreadablePageStopsWithoutMoving() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day))
        let n = job.beginPage(now: job.end)
        _ = job.positions(page: n, count: 2, now: job.end)
        job.note(readable: false, now: job.end)
        XCTAssertEqual(job.finishPage(n), .failed)
        XCTAssertFalse(job.running)
        XCTAssertEqual(job.from, start)
    }

    func testOneBadMessageLaterDoesNotBlock() {
        var job = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(100 * day))
        for readable in [true, false] {
            let n = job.beginPage(now: job.end)
            _ = job.positions(page: n, count: 1, now: job.end)
            job.note(readable: readable, now: job.end)
            XCTAssertEqual(job.finishPage(n), .page)
        }
    }

    func testRunOfAnEarlierExportIsRefused() {
        var old = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day), lastPage: 1_000)
        var new = ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(day), lastPage: 2_000)
        let a = old.beginPage(now: old.end), b = new.beginPage(now: new.end)
        _ = new.positions(page: b, count: 1, now: new.end)
        XCTAssertEqual(new.finishPage(a), .nothing)
        XCTAssertEqual(new.finishPage(b), .done)
    }

    func testSenders() throws {
        XCTAssertEqual(Senders.parse(" Alpha | |beta|"), ["Alpha", "beta"])
        let wanted = ["Al.pha", "بنك"]
        let regex = try NSRegularExpression(pattern: Senders.pattern(wanted))
        for name in ["AL.PHA-SHOP", "Alxpha", "بنك تجريبي", "", "other"] {
            let hit = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
            XCTAssertEqual(hit, Senders.matches(name, wanted), name)
        }
        let none = try NSRegularExpression(pattern: Senders.pattern([]))
        XCTAssertNil(none.firstMatch(in: "x", range: NSRange(location: 0, length: 1)))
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
        try await export.start(wanted: ["alp"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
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
        try await export.start(wanted: ["alp"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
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
        try await export.start(wanted: ["alp"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        let json = "{\"chat\":\"Alpha\",\"date\":\"2020-11-04T17:04:05Z\",\"body\":\"a\"}"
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
        try await export.start(wanted: ["alp"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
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
        try await export.start(wanted: ["alp"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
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

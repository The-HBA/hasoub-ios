import XCTest
@testable import HasoubCore

private let day: TimeInterval = 86_400
private let start = Date(timeIntervalSince1970: 1_550_000_000)

private func job(days: Double) -> ImportJob {
    ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(days * day), lastPage: 0)
}

@discardableResult
private func oneRun(_ j: inout ImportJob, _ count: Int, now: Date) -> ImportJob.Next {
    let n = j.beginPage(now: now)
    _ = j.positions(page: n, count: count, names: Array(repeating: "a", count: count), now: now)
    if count > 0 { j.note(readable: true, now: now) }
    return j.finishPage(n, now: now)
}

final class LastDatesTests: XCTestCase {
    /// The phone locked during the last run; the news came after the run had ended.
    func testAnEmptyLastRunIsReadAgainBeforeFinishing() {
        var j = job(days: 1)
        let now = j.end
        XCTAssertEqual(oneRun(&j, 0, now: now), .page)
        XCTAssertFalse(j.finished)
        XCTAssertLessThanOrEqual(j.percent, 99)
        XCTAssertEqual(j.beginPage(now: now + 2), 0)        // too soon: the news may still be on its way
        j.noteLock(now: now + 5)
        j.noteUnlock()
        XCTAssertEqual(oneRun(&j, 3, now: now + 40), .done)
    }

    func testAGenuinelyEmptyEndFinishesOnTheSecondRead() {
        var j = job(days: 1)
        let now = j.end
        XCTAssertEqual(oneRun(&j, 0, now: now), .page)
        XCTAssertEqual(oneRun(&j, 0, now: now + 20), .done)
        XCTAssertEqual(j.percent, 100)
    }

    func testLateLockNewsGoesBackToTheEarliestEmptyRun() {
        var j = job(days: 100)
        let now = j.end
        oneRun(&j, 0, now: now)
        oneRun(&j, 0, now: now + 10)
        j.noteLock(now: now + 15)
        XCTAssertEqual(j.from, start)
        XCTAssertEqual(j.pages, 0)
    }
}

final class LimitFalseAlarmTests: XCTestCase {
    func testASteadyHistoryIsNotTakenForALimit() {
        let dates = (0..<4_000).map { start.addingTimeInterval(Double($0) * 5_500) }
        var j = job(days: 260)
        let r = playHistory(dates, wanted: dates.map { _ in true }, &j)
        XCTAssertEqual(r.found, 4_000)
        XCTAssertNil(j.cutOffAt)
    }

    /// One stretch holding exactly as many as the limit proves nothing about the limit.
    func testAStretchHoldingExactlyTheLimitDoesNotClearIt() {
        var dates = (0..<50).map { start.addingTimeInterval(Double($0) * 12_000 + 1) }
        dates += (0..<2_000).map { start.addingTimeInterval(8 * day + Double($0) * 900) }
        var j = job(days: 40)
        XCTAssertEqual(playHistory(dates, wanted: dates.map { _ in true }, &j, limit: 50).found, dates.count)
    }

    /// Main needs 72, 72, 72, 125, 139, 160, 274 and 274 runs for these.
    func testHistoriesLikeTheOwnersCostLittleMoreThanOnMain() {
        let main = [72, 72, 72, 125, 139, 160, 274, 274]
        for (c, was) in zip(ownerCases, main) {
            var h = ownerHistory(others: c.others, seed: c.seed)
            let r = playHistory(h.dates, wanted: h.wanted, &h.job)
            print("BRANCH others \(c.others) seed \(c.seed): runs \(r.runs), main \(was)")
            XCTAssertEqual(r.found, 6_000)
            XCTAssertLessThanOrEqual(r.runs, was + 6, "others \(c.others) seed \(c.seed)")
            XCTAssertNil(h.job.cutOffAt, "others \(c.others) seed \(c.seed)")
        }
    }
}

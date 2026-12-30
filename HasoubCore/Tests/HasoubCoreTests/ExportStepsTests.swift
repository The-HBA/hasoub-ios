import XCTest
@testable import HasoubCore

private let day: TimeInterval = 86_400
private let start = Date(timeIntervalSince1970: 1_550_000_000)

private func job(days: Double = 100) -> ImportJob {
    ImportJob(wanted: ["a"], start: start, end: start.addingTimeInterval(days * day))
}

/// One whole Shortcut run with `count` messages of a chosen chat.
@discardableResult
private func oneRun(_ job: inout ImportJob, _ count: Int, now: Date) -> ImportJob.Next {
    let n = job.beginPage(now: now)
    _ = job.positions(page: n, count: count, names: Array(repeating: "a", count: count), now: now)
    if count > 0 { job.note(readable: true, now: now) }
    return job.finishPage(n, now: now)
}

final class LockTests: XCTestCase {
    func testLockedRunGetsNoPageAndCountsNothing() {
        var j = job()
        let now = j.end
        for i in 1...10 {
            XCTAssertEqual(j.beginPage(now: now + Double(i) * 700, locked: true), 0)
        }
        XCTAssertTrue(j.held)
        XCTAssertTrue(j.running)
        XCTAssertFalse(j.stuck)
        XCTAssertEqual(j.attempts, 0)
        XCTAssertEqual(j.from, start)
        XCTAssertGreaterThan(j.pageStart(now: now), now)        // Find Message must find nothing
        XCTAssertGreaterThan(j.beginPage(now: now + 8_000), 0)
        XCTAssertFalse(j.held)
        XCTAssertEqual(j.pageStart(now: now), start.addingTimeInterval(-1))
    }

    func testEmptyResultOfALockedPhoneIsNotAnEmptyPeriod() {
        var j = job()
        let now = j.end
        let n = j.beginPage(now: now)
        XCTAssertEqual(j.positions(page: n, count: 0, names: [], now: now, locked: true), [])
        XCTAssertEqual(j.finishPage(n, now: now), .held)
        XCTAssertEqual(j.from, start)
    }

    func testLockedAtTheEndOfARun() {
        var j = job()
        let now = j.end
        let n = j.beginPage(now: now)
        _ = j.positions(page: n, count: 3, names: ["a", "a", "a"], now: now)
        XCTAssertEqual(j.finishPage(n, now: now, locked: true), .held)
        XCTAssertEqual(j.from, start)
        XCTAssertEqual(j.pages, 0)
    }

    /// Locked and unlocked again inside one run: the app heard the lock, so the run does not count.
    func testLockInTheMiddleCancelsTheRun() {
        var j = job()
        let now = j.end
        let n = j.beginPage(now: now)
        j.noteLock(now: now + 1)
        j.noteUnlock()
        XCTAssertEqual(j.positions(page: n, count: 0, names: [], now: now + 2), [])
        XCTAssertEqual(j.finishPage(n, now: now + 3), .held)
        XCTAssertEqual(j.from, start)
        XCTAssertEqual(oneRun(&j, 3, now: now + 30), .page)
        XCTAssertGreaterThan(j.from, start)
    }

    /// iOS keeps data readable for some seconds after a lock, so an empty run just before the news is read again.
    func testEmptyRunJustBeforeTheLockIsReadAgain() {
        var j = job()
        let now = j.end
        oneRun(&j, 0, now: now)
        let percent = j.percent, reached = j.reached
        XCTAssertGreaterThan(j.from, start)
        j.noteLock(now: now + 5)
        XCTAssertEqual(j.from, start)
        XCTAssertEqual(j.pages, 0)
        XCTAssertEqual(j.percent, percent)          // never backwards
        XCTAssertEqual(j.reached, reached)
        j.noteLock(now: now + 6)
        XCTAssertEqual(j.from, start)
    }

    func testAnOlderOrFullRunIsKept() {
        var j = job()
        oneRun(&j, 0, now: j.end)
        var from = j.from
        j.noteLock(now: j.end + 300)
        XCTAssertEqual(j.from, from)
        oneRun(&j, 3, now: j.end + 400)
        from = j.from
        j.noteLock(now: j.end + 401)
        XCTAssertEqual(j.from, from)
    }

    func testRetriesGetRarerWhileLocked() {
        var j = job()
        _ = j.beginPage(now: j.end, locked: true)
        XCTAssertEqual(j.retryDelays.first, 60)
        for _ in 0..<20 { _ = j.beginPage(now: j.end, locked: true) }
        XCTAssertEqual(j.retryDelays, [28_800])
    }

    func testAPausedExportIsNotHeld() {
        var j = job()
        j.pause()
        j.noteLock(now: j.end)
        XCTAssertFalse(j.held)
        XCTAssertEqual(j.beginPage(now: j.end, locked: true), 0)
        XCTAssertFalse(j.held)
    }

    func testUnreadableMessagesOfACancelledRunAreNotReported() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let export = ChatExport(directory: directory)
        try await export.start(wanted: ["a"], from: start, to: start + day)
        _ = try await export.withJob { $0.noteLock(now: start) }
        try await export.add(handedOver: "")
        let state = try await export.state()
        XCTAssertEqual(state.unreadable, 0)
    }
}

final class LimitGuardTests: XCTestCase {
    /// The Shortcut's Find Message stops at a lower limit than the app asked for.
    private func play(limit: Int, dates: [Date], _ j: inout ImportJob) -> Set<Date> {
        var got = Set<Date>()
        var now = j.end
        for _ in 0..<5_000 {
            now += 30
            let n = j.beginPage(now: now)
            let a = j.pageStart(now: now), b = j.pageEnd(now: now)
            let found = Array(dates.filter { $0 > a && $0 < b }.prefix(limit))
            for p in j.positions(page: n, count: found.count, names: found.map { _ in "a" }, now: now) {
                got.insert(found[p - 1])
            }
            if j.finishPage(n, now: now) != .page { break }
        }
        return got
    }

    func testNothingIsLostWithALowerRoundLimit() {
        let dates = (0..<12_000).map { start.addingTimeInterval(Double($0) * 450) }
        for limit in [25, 50, 100, 200] {
            var j = job(days: 70)
            XCTAssertEqual(play(limit: limit, dates: dates, &j).count, dates.count, "limit \(limit)")
            XCTAssertTrue(j.finished)
            XCTAssertEqual(j.cutOffAt, limit)
        }
    }

    func testTheRightLimitRaisesNoWarning() {
        let dates = (0..<9_000).map { start.addingTimeInterval(Double($0) * 900) }
        var j = job(days: 100)
        XCTAssertEqual(play(limit: ImportJob.pageLimit, dates: dates, &j).count, dates.count)
        XCTAssertNil(j.cutOffAt)
    }

    func testARoundCountIsReadAgainWithoutAWarning() {
        var j = job()
        XCTAssertEqual(oneRun(&j, 50, now: j.end), .page)
        XCTAssertEqual(j.from, start)               // read again, smaller
        XCTAssertNil(j.cutOffAt)
        oneRun(&j, 24, now: j.end)
        XCTAssertGreaterThan(j.from, start)
    }

    func testARoundCountBelowOneAlreadySeenIsBelieved() {
        var j = job()
        oneRun(&j, 61, now: j.end)
        let from = j.from
        oneRun(&j, 50, now: j.end)
        XCTAssertGreaterThan(j.from, from)
    }
}

final class StepsTests: XCTestCase {
    func testPercentReaches100OnlyWhenFinished() {
        var j = job(days: 1_000)
        var last = 0
        var now = j.end
        while !j.finished {
            now += 30
            oneRun(&j, 0, now: now)
            XCTAssertGreaterThanOrEqual(j.percent, last)
            XCTAssertEqual(j.percent == 100, j.finished)
            last = j.percent
        }
        var almost = ImportJob(wanted: ["a"], start: start, end: start + 7 * day + 1)
        oneRun(&almost, 0, now: almost.end)
        XCTAssertEqual(almost.percent, 99)
    }

    func testStopKeepsTheExportAndCanGoOn() {
        var j = job()
        oneRun(&j, 3, now: j.end)
        let from = j.from
        j.stop()
        XCTAssertTrue(j.stopped)
        XCTAssertFalse(j.running)
        XCTAssertEqual(j.beginPage(now: j.end), 0)
        XCTAssertLessThan(j.percent, 100)
        j.resume()
        XCTAssertFalse(j.stopped)
        XCTAssertEqual(j.from, from)
    }

    func testWhichScreenOpens() {
        XCTAssertEqual(ExportScreen.of(job: nil, hasMessages: false), .setup)
        XCTAssertEqual(ExportScreen.of(job: nil, hasMessages: true), .finished)
        var j = job()
        XCTAssertEqual(ExportScreen.of(job: j, hasMessages: false), .progress)
        j.pause()
        XCTAssertEqual(ExportScreen.of(job: j, hasMessages: true), .progress)
        j.stop()
        XCTAssertEqual(ExportScreen.of(job: j, hasMessages: true), .finished)
        var done = job(days: 1)
        oneRun(&done, 0, now: done.end)
        oneRun(&done, 0, now: done.end + 30)
        XCTAssertEqual(ExportScreen.of(job: done, hasMessages: false), .finished)
    }

    /// The state exactly as 0.4.0 wrote it, stopped in the middle of an export.
    func testStateOfVersion040Opens() throws {
        let old = """
        {"saved":12,"unreadable":1,"job":{"wanted":["a"],"start":600000000,"end":700000000,"from":650000000,
        "window":604800,"phase":"reading","attempts":1,"running":true,"finished":false,"stuck":false,"pages":9,
        "lookedAt":340,"overfull":0,"openedInFull":0,"seen":["a","b"],"begun":true,"pageCount":40,"page":123004,
        "savedAny":true,"pageUnreadable":0,"lastActivity":650000100}}
        """
        let state = try JSONDecoder().decode(ExportState.self, from: Data(old.utf8))
        var j = try XCTUnwrap(state.job)
        XCTAssertEqual(state.saved, 12)
        XCTAssertEqual(j.percent, 50)
        XCTAssertEqual(j.reached, j.from)
        XCTAssertFalse(j.held)
        XCTAssertFalse(j.stopped)
        XCTAssertNil(j.cutOffAt)
        XCTAssertEqual(j.finishPage(123004, now: Date()), .page)
        XCTAssertEqual(try JSONDecoder().decode(ImportJob.self, from: JSONEncoder().encode(j)), j)
    }
}

final class LockGraceTests: XCTestCase {
    /// Going back after a lock counts some messages twice; that must not look like a lower limit.
    func testALockWhileAStretchIsCheckedRaisesNoWarning() {
        let dates = (0..<50).flatMap { [start.addingTimeInterval(4 * day + Double($0) * 60),
                                        start.addingTimeInterval(6 * day + Double($0) * 60)] }
        for lockAfter in 1...12 {
            var j = job(days: 30)
            var now = j.end
            var found = Set<Date>()
            var runs = 0
            while j.running && runs < 200 {
                runs += 1
                now += 25
                let n = j.beginPage(now: now)
                let from = j.pageStart(now: now), to = j.pageEnd(now: now)
                let hits = dates.filter { $0 > from && $0 < to }
                if !j.positions(page: n, count: hits.count, names: hits.map { _ in "a" }, now: now).isEmpty {
                    found.formUnion(hits)
                    j.note(readable: true, now: now)
                }
                _ = j.finishPage(n, now: now)
                if runs == lockAfter {
                    j.noteLock(now: now + 5)
                    j.noteUnlock()
                    now += 60
                }
            }
            XCTAssertTrue(j.finished, "lock after run \(lockAfter)")
            XCTAssertEqual(found.count, 100, "lock after run \(lockAfter)")
            XCTAssertNil(j.cutOffAt, "lock after run \(lockAfter)")
        }
    }

    /// Data still looks readable for some seconds after a lock: no run may start then.
    func testNoRunStartsRightAfterALock() {
        var j = job()
        let now = j.end
        j.noteLock(now: now)
        XCTAssertTrue(j.lockIsFresh(now: now + 2))
        XCTAssertEqual(j.beginPage(now: now + 2), 0)
        XCTAssertTrue(j.held)
        XCTAssertGreaterThan(j.beginPage(now: now + 20), 0)
    }

    func testAnUnlockEndsTheDoubtAtOnce() {
        var j = job()
        let now = j.end
        j.noteLock(now: now)
        j.noteUnlock()
        XCTAssertFalse(j.lockIsFresh(now: now + 2))
        XCTAssertGreaterThan(j.beginPage(now: now + 2), 0)
    }
}

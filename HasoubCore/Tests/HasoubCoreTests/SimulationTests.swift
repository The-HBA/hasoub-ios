import XCTest
@testable import HasoubCore

/// The phone, the Shortcut and the user, on one clock.
private struct Phone {
    var random: Seeded
    var job: ImportJob
    let dates: [Date]
    let limit: Int
    var now: Date
    var found = Set<Int>()
    private var lockedSince: Date?, unlockAt = Date.distantPast, newsAt: Date?

    init(random: Seeded, job: ImportJob, dates: [Date], limit: Int) {
        (self.random, self.job, self.dates, self.limit, now) = (random, job, dates, limit, job.end)
    }

    mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &random) < p }

    /// Locked: a search finds nothing at once, but data reads as readable for ten more seconds.
    var locked: Bool { lockedSince != nil }
    var reportsLocked: Bool { lockedSince.map { now.timeIntervalSince($0) >= 10 } ?? false }

    mutating func pass(_ seconds: TimeInterval) {
        var left = seconds
        while left > 0 {
            let step = min(1, left)
            left -= step
            now += step
            if let at = newsAt, now >= at { job.noteLock(now: now); newsAt = nil }
            if locked && newsAt == nil && now >= unlockAt { job.noteUnlock(); lockedSince = nil }
        }
    }

    mutating func maybeLock(_ p: Double) {
        guard !locked, chance(p) else { return }
        lockedSince = now
        newsAt = now + Double.random(in: 0...10, using: &random)
        unlockAt = now + Double.random(in: 11...600, using: &random)
        if newsAt! <= now { job.noteLock(now: now); newsAt = nil }
    }

    /// One Shortcut run; a lock can fall before any of its actions.
    mutating func shortcutRun(locks: Double, depth: Int = 0) {
        maybeLock(locks)
        let n = job.beginPage(now: now, locked: reportsLocked)
        pass(Double.random(in: 0...3, using: &random))
        maybeLock(locks)
        let a = job.pageStart(now: now), b = job.pageEnd(now: now)
        var low = 0, high = dates.count
        while low < high { let m = (low + high) / 2; if dates[m] > a { high = m } else { low = m + 1 } }
        var page: [Int] = []
        while !locked && low < dates.count && dates[low] < b && page.count < limit { page.append(low); low += 1 }
        maybeLock(locks)
        let open = job.positions(page: n, count: page.count, names: page.map { _ in "a" }, now: now, locked: reportsLocked)
        if !open.isEmpty {
            pass(Double.random(in: 1...40, using: &random))
            if depth == 0 && chance(0.03) {                 // a second run starts while this one works
                shortcutRun(locks: locks, depth: 1)
            }
            if chance(0.04) { return }                      // the run dies half way
            for p in open { found.insert(page[p - 1]) }
            job.note(readable: true, now: now)
        }
        if chance(0.03) { pass(Double.random(in: 300...900, using: &random)) }   // the run hangs
        maybeLock(locks)
        pass(Double.random(in: 0...2, using: &random))
        _ = job.finishPage(n, now: now, locked: reportsLocked)
    }
}

final class SimulationTests: XCTestCase {
    func testEveryMessageIsFoundWhateverHappens() {
        var bad: [String] = []
        for seed in UInt64(1)...600 {
            var random = Seeded(state: seed)
            let start = Date(timeIntervalSince1970: 1_550_000_000)
            let span = Double(Int.random(in: 1...500, using: &random)) * 86_400
            var dates: [Date] = []
            // Spread out, with busy days; never closer than the shortest window can tell apart.
            var taken = Set<Int>()
            for _ in 0..<Int.random(in: 0...6, using: &random) {
                let at = Int.random(in: 0..<Int(span) - 1, using: &random)
                for i in 0..<Int.random(in: 1...700, using: &random) { taken.insert((at + i * 40) / 5 * 5) }
            }
            for _ in 0..<Int.random(in: 0...1_500, using: &random) {
                taken.insert(Int.random(in: 0..<Int(span), using: &random) / 5 * 5)
            }
            dates = taken.filter { Double($0) < span }.sorted().map { start + Double($0) }
            let limit = [25, 50, 100, 200, 500].randomElement(using: &random)!
            let locks = [0, 0.02, 0.1].randomElement(using: &random)!
            var phone = Phone(random: random, job: ImportJob(wanted: ["a"], start: start, end: start + span, lastPage: 0),
                              dates: dates, limit: limit)
            var runs = 0
            while !phone.job.finished && runs < 6_000 {
                runs += 1
                phone.shortcutRun(locks: locks)
                if phone.chance(0.01) { phone.job.stop(); phone.pass(30); phone.job.resume() }
                if phone.job.stuck { phone.job.resume() }
                // The next run: at once, or after the restart of a broken one.
                phone.pass(phone.chance(0.9) ? phone.job.waitBeforeNext(now: phone.now) : 600)
                if phone.job.held { phone.pass(Double.random(in: 30...300, using: &phone.random)) }
            }
            if !phone.job.finished || phone.found.count != dates.count {
                bad.append("seed \(seed) limit \(limit) locks \(locks): \(phone.found.count)/\(dates.count), finished \(phone.job.finished), runs \(runs)")
            }
        }
        XCTAssertTrue(bad.isEmpty, "\(bad.count) histories:\n" + bad.prefix(12).joined(separator: "\n"))
    }
}

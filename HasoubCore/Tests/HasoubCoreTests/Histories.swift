import XCTest
@testable import HasoubCore

/// Seeded, so every run of the tests sees the same invented histories.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Plays a faithful Shortcut without locks; `wanted` says which messages are of a chosen chat.
func playHistory(_ dates: [Date], wanted: [Bool], _ job: inout ImportJob, limit: Int = ImportJob.pageLimit) -> (found: Int, runs: Int) {
    var found = Set<Int>(), runs = 0, now = job.end
    while runs < 20_000 && !job.finished {
        runs += 1
        now += 30
        let n = job.beginPage(now: now)
        let a = job.pageStart(now: now), b = job.pageEnd(now: now)
        var low = 0, high = dates.count
        while low < high { let m = (low + high) / 2; if dates[m] > a { high = m } else { low = m + 1 } }
        var page: [Int] = []
        while low < dates.count && dates[low] < b && page.count < limit { page.append(low); low += 1 }
        for p in job.positions(page: n, count: page.count, names: page.map { wanted[$0] ? "a" : "b" }, now: now) {
            found.insert(page[p - 1])
        }
        _ = job.finishPage(n, now: now)
    }
    return (found.count, runs)
}

/// 6,000 wanted messages in the last 7 of 17 searched years, among `others` messages of other chats.
func ownerHistory(others: Int, seed: UInt64) -> (dates: [Date], wanted: [Bool], job: ImportJob) {
    var random = Seeded(state: seed)
    let day = 86_400.0, start = 1_262_304_000.0, end = start + 17 * 365 * day, first = end - 7 * 365 * day
    var all: [(Double, Bool)] = []
    for i in 0..<(6_000 + others) {
        all.append((Double.random(in: first..<end, using: &random).rounded(.down), i < 6_000))
    }
    all.sort { $0.0 < $1.0 }
    return (all.map { Date(timeIntervalSince1970: $0.0) }, all.map(\.1),
            ImportJob(wanted: ["a"], start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end), lastPage: 0))
}

let ownerCases: [(others: Int, seed: UInt64)] = [(0, 1), (0, 2), (5_000, 3), (20_000, 4), (20_000, 5), (40_000, 6), (80_000, 7), (80_000, 8)]

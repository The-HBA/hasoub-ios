import XCTest
@testable import HasoubCore

final class NotesTests: XCTestCase {
    /// The iPhone's automation runs the Shortcut on a notification whose title contains this.
    func testThePageNotificationKeepsItsTitle() {
        XCTAssertEqual(PageNotification.title, "hasoub import")
        XCTAssertTrue(ShortcutGuide.trigger.contains("Title contains \"hasoub import\""))
    }

    /// The Shortcut may compare the result of "Send waiting messages", so it reads as in 0.5.
    func testTheResultOfSendingReadsAsItDid() {
        XCTAssertEqual(SendNote.notPaired.english, "Not paired: open hasoub and pair first.")
        XCTAssertEqual(SendNote.nothingWaiting.english, "Nothing waiting.")
        XCTAssertEqual(SendNote.soFar(stored: 3, waiting: 7).english, "Sent 3 so far; 7 still waiting for the next run.")
        XCTAssertEqual(SendNote.failed(storedBefore: nil, reason: "R.", waiting: 2).english, "R. 2 still waiting.")
        XCTAssertEqual(SendNote.failed(storedBefore: 5, reason: "R.", waiting: 2).english,
                       "Sent 5 before the error. R. 2 still waiting.")
        XCTAssertEqual(SendNote.sent(stored: 4, invalid: 0).english, "Sent: hasoub stored 4.")
        XCTAssertEqual(SendNote.sent(stored: 4, invalid: 1).english, "Sent: hasoub stored 4, 1 refused as invalid.")
    }

    func testAnUnexpectedAnswerCanBeTranslated() {
        let found = IngestOutcome.translatable(IngestOutcome.explain(502))
        XCTAssertEqual(found.key, "Unexpected answer %@.")
        XCTAssertEqual(found.values, ["502"])
        let plain = IngestOutcome.translatable(IngestOutcome.explain(401))
        XCTAssertEqual(plain.key, IngestOutcome.explain(401))
        XCTAssertEqual(plain.values, [])
    }
}

import XCTest

/// Kickoff reminders on the television, which shows no notifications: a
/// game's page rings its bell for the viewer's phone, once a phone of theirs
/// takes reminders (`-TVScoresReminders` stands for it).
final class RemindersFlow: FlowCase {
    func testAGamesPageRingsItsBell() {
        let app = Flow.launch(extra: ["-TVScoresReminders", "-TVScoresGame", "scheduled:nfl:tv"], ready: "How to Watch")
        let pill = app.buttons["reminder.pill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "a game to come has Remind me")
        XCTAssertEqual(pill.value as? String, "Off", "neither side followed: no reminder yet")
        XCTAssertTrue(Flow.walk(.down, until: pill, limit: 4), "the remote reaches it under the header")
        Flow.remote.press(.select)
        let rung = NSPredicate(format: "value == %@", "On")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: rung, object: pill)], timeout: 5), .completed,
                       "a press rings it")
    }

    func testWithoutAPhoneTheTelevisionHasNoBell() {
        let app = Flow.launch(extra: ["-TVScoresGame", "scheduled:nfl:tv"], ready: "How to Watch")
        XCTAssertTrue(app.buttons["watch.espn"].waitForExistence(timeout: 10), "the page is up")
        XCTAssertFalse(app.buttons["reminder.pill"].exists, "no phone takes reminders: no bell that would ring nowhere")
    }
}

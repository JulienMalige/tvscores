import Foundation
import Testing
@testable import TVScores

/// What a device remembers having told the proxy of a phone's reminders
/// (`ReminderSync.Ledger`): what goes again, and when the proxy is asked to
/// forget.
@Suite("Reminder sync")
struct ReminderSyncTests {
    private static let now = Date(timeIntervalSince1970: 1_797_000_000) // 2026-12-12
    private let first = Data("first".utf8)
    private let second = Data("second".utf8)

    private static func ledger() -> ReminderSync.Ledger {
        ReminderSync.Ledger(defaults: UserDefaults(suiteName: "ledger-\(UUID().uuidString)")!)
    }

    @Test("the same body is not sent again within the hour; another one is, and the same after the hour")
    func fresh() {
        let ledger = Self.ledger()
        ledger.answered(200, to: first, for: "t", now: Self.now)
        #expect(ledger.isFresh(first, for: "t", now: Self.now.addingTimeInterval(60)))
        #expect(!ledger.isFresh(second, for: "t", now: Self.now.addingTimeInterval(60)))
        #expect(!ledger.isFresh(first, for: "t", now: Self.now.addingTimeInterval(ReminderSync.Ledger.fresh + 1)))
    }

    @Test("a send turned away keeps what the proxy held, so turning reminders off still asks it to forget")
    func refusalKeepsTheRecord() {
        let ledger = Self.ledger()
        ledger.answered(200, to: first, for: "t", now: Self.now)
        ledger.answered(429, to: second, for: "t", now: Self.now)
        ledger.answered(502, to: second, for: "t", now: Self.now)
        #expect(ledger.holds("t"))
        #expect(ledger.isFresh(first, for: "t", now: Self.now), "the body it held")
        #expect(!ledger.isFresh(second, for: "t", now: Self.now), "the one turned away goes again")
    }

    @Test("no answer may mean the proxy took it: held, and sent again")
    func noAnswer() {
        let ledger = Self.ledger()
        ledger.answered(nil, to: first, for: "t", now: Self.now)
        #expect(ledger.holds("t"))
        #expect(!ledger.isFresh(first, for: "t", now: Self.now))
    }

    @Test("a proxy that holds nothing for the phone, or has forgotten it, clears it")
    func cleared() {
        let ledger = Self.ledger()
        for status in [404, 410] {
            ledger.answered(200, to: first, for: "t", now: Self.now)
            ledger.answered(status, to: first, for: "t", now: Self.now)
            #expect(!ledger.holds("t"), "\(status)")
        }
        ledger.answered(200, to: first, for: "t", now: Self.now)
        ledger.forgot("t")
        #expect(!ledger.holds("t"))
    }
}

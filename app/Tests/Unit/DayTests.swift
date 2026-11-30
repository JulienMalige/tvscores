import Foundation
import Testing
@testable import TVScores

/// The strip of days: how the proxy's buckets become yesterday, today and
/// the next seven days, and which day a page opens on.
@Suite("Days")
struct DayTests {
    private static func sample(_ name: String) throws -> Data {
        let url = try #require(Bundle.main.url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    @Test("the strip's days split Upcoming: each game on its own day, every one on one of them")
    func stripSplitsUpcoming() throws {
        let board = try ScoreboardDecoder.make().decode(Scoreboard.self, from: Self.sample("sample-scoreboard"))
        // The zone the sample was captured in, whatever the runner's.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: board.tz))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: board.generatedAt)))
        let first = board.groups(for: .ahead(1), calendar: calendar).flatMap(\.events)
        #expect(!first.isEmpty, "the sample has games tomorrow")
        #expect(first.allSatisfy { e in ([e.start] + (e.sessions ?? []).map(\.start)).contains { calendar.isDate($0, inSameDayAs: tomorrow) } },
                "a game, or a weekend with a session, on tomorrow itself")
        let matches = { (day: Day) in Set(board.groups(for: day, calendar: calendar).flatMap(\.events).filter { $0.kind == .match }.map(\.id)) }
        let split = (1...7).map { matches(.ahead($0)) }
        #expect(split.reduce(Set()) { $0.union($1) } == matches(.upcoming), "the seven days hold Upcoming's matches")
        #expect(split.map(\.count).reduce(0, +) == matches(.upcoming).count, "each match on one day only")
    }

    @Test("a competition opened for its games lands on its first day with some")
    func firstDayWithGames() throws {
        let board = try ScoreboardDecoder.make().decode(Scoreboard.self, from: Self.sample("sample-scoreboard"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: board.tz))
        let group = try #require(board.groups(for: .upcoming, calendar: calendar).first)
        let keep = { (g: LeagueGroup) in g.id == group.id }
        let day = try #require(board.firstDay(where: keep, calendar: calendar))
        #expect(day != .yesterday, "from today on")
        #expect(board.groups(for: day, calendar: calendar).contains(where: keep))
        let earlier = Day.strip.dropFirst().prefix { $0 != day }
        #expect(earlier.allSatisfy { !board.groups(for: $0, calendar: calendar).contains(where: keep) }, "no earlier day has its games")
        #expect(board.firstDay(where: { _ in false }, calendar: calendar) == nil)
        let today = calendar.startOfDay(for: board.generatedAt)
        #expect(board.date(of: .today, calendar: calendar) == today)
        #expect(board.date(of: .ahead(2), calendar: calendar) == calendar.date(byAdding: .day, value: 2, to: today))
        #expect(board.date(of: .upcoming, calendar: calendar) == nil)
    }

    @Test("a day's name survives a launch argument and a usage event")
    func dayNames() {
        for day in Day.strip + [.upcoming] { #expect(Day(rawValue: day.rawValue) == day) }
        #expect(Day.ahead(3).rawValue == "today+3")
        #expect(Day(rawValue: "today+8") == nil, "past the week the proxy looks ahead")
        #expect(Day.upcoming.onStrip == .ahead(1))
    }
}

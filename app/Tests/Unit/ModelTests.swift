import Foundation
import Testing
@testable import TVScores

/// The model: the proxy's JSON becoming the types every screen reads.
///
/// Judged against the same bundled sample the CI screenshots use, so a field
/// the proxy adds or drops is caught here before it is caught on a television.
@Suite("Model")
struct ModelTests {
    private static func sample(_ name: String) throws -> Data {
        let url = try #require(Bundle.main.url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    @Test("the bundled scoreboard decodes whole")
    func scoreboardDecodes() throws {
        let board = try ScoreboardDecoder.make().decode(Scoreboard.self, from: Self.sample("sample-scoreboard"))
        #expect(!board.leagues.isEmpty)
        #expect(board.groups(for: .today).count + board.groups(for: .upcoming).count > 0)
        #expect(board.tz == "America/Sao_Paulo", "captured in Julien's zone, as AGENTS.md says it must be")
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

    @Test("a day's name survives a launch argument and a usage event")
    func dayNames() {
        for day in Day.strip + Day.switchDays { #expect(Day(rawValue: day.rawValue) == day) }
        #expect(Day.ahead(3).rawValue == "today+3")
        #expect(Day(rawValue: "today+8") == nil, "past the week the proxy looks ahead")
        #expect(Day.upcoming.onStrip == .ahead(1))
        #expect(Day.ahead(5).onSwitch == .upcoming)
    }

    @Test("a state the proxy has not taught us reads as other, never as a crash")
    func unknownStateIsOther() throws {
        let json = #"{"state":"halftime-of-the-future","clock":null,"detail":null,"note":null}"#
        let status = try JSONDecoder().decode(Status.self, from: Data(json.utf8))
        #expect(status.state == .other)
    }

    @Test("a league id is a number from one provider and a word from another")
    func flexibleIds() throws {
        #expect(try JSONDecoder().decode(FlexibleID.self, from: Data("4328".utf8)).raw == "4328")
        #expect(try JSONDecoder().decode(FlexibleID.self, from: Data(#""standard""#.utf8)).raw == "standard")
    }

    @Test("the standings bundle decodes, and a table of marques carries its badges")
    func standingsDecode() throws {
        let bundle = try ScoreboardDecoder.make().decode(StandingsBundle.self, from: Self.sample("sample-standings"))
        let f1 = try #require(bundle.standings["f1:f1"])
        let constructors = try #require(f1.tables.first { $0.id == "constructors" })
        // Alpine and Williams keep their initials by design: their lockups
        // carry only a sponsor mark. The podium three always have a marque.
        #expect(constructors.rows.prefix(3).allSatisfy { $0.logo != nil }, "the leading constructors have their marques")
        #expect(constructors.rows.allSatisfy { $0.sub?.contains(",") == true }, "and every one has its drivers under it")
        let drivers = try #require(f1.tables.first { $0.id == "drivers" })
        #expect(drivers.rows.first?.pos == 1)
        #expect(bundle.standings.values.allSatisfy { $0.source == nil }, "our feeds' own tables credit no one")
    }

    @Test("a rugby table names the Wikipedia article it comes from, and the games it does not count yet")
    func standingsSource() throws {
        let json = #"""
        {"updatedAt":"2026-11-09T12:00:00.000Z","tables":[{"id":"pool-1","columns":["p","w","d","l","pd","bp","pts"],
          "rows":[{"pos":1,"name":"Leinster","cells":["1","1","0","0","+25","1","5"],"value":5}],
          "lines":[{"after":3,"line":"solid"}],"legend":[{"from":1,"to":3,"key":"r16"}]}],
         "source":{"site":"wikipedia","title":"2026–27 European Rugby Champions Cup",
          "url":"https://en.wikipedia.org/wiki/2026%E2%80%9327_European_Rugby_Champions_Cup","license":"CC BY-SA 4.0","missing":2}}
        """#
        let standings = try ScoreboardDecoder.make().decode(Standings.self, from: Data(json.utf8))
        #expect(standings.source == StandingsSource(site: "wikipedia", title: "2026–27 European Rugby Champions Cup", license: "CC BY-SA 4.0", missing: 2))
        #expect(standings.tables[0].rows[0].cells?.count == standings.tables[0].columns?.count)
    }

    @Test("kickoff times arrive as instants, not as wall-clock guesses")
    func startsAreInstants() throws {
        let board = try ScoreboardDecoder.make().decode(Scoreboard.self, from: Self.sample("sample-scoreboard"))
        let events = Day.allCases.flatMap { board.groups(for: $0) }.flatMap(\.events)
        #expect(!events.isEmpty)
        // A start decoded in the wrong zone lands hours from every other start
        // of the same fixture list; none is more than nine days from generation.
        for e in events {
            #expect(abs(e.start.timeIntervalSince(board.generatedAt)) < 9 * 86400, "\(e.id)")
        }
    }

    @Test("one stale sport makes the whole board say so")
    func staleSurfaces() throws {
        var json = try #require(JSONSerialization.jsonObject(with: Self.sample("sample-scoreboard")) as? [String: Any])
        var stale = try #require(json["stale"] as? [String: Bool])
        #expect(!stale.values.contains(true), "the sample was captured with every source answering")
        stale["nfl"] = true
        json["stale"] = stale
        let board = try ScoreboardDecoder.make().decode(Scoreboard.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(board.isStale)
    }

    @Test("a row is known by its nickname when it has one, and a non-finisher by its outcome")
    func rowIdentities() throws {
        let lions = try JSONDecoder().decode(TeamRef.self, from: Data(#"{"name":"Detroit Lions","short":"DET","nick":"Lions"}"#.utf8))
        #expect(lions.label == "Lions")
        let inter = try JSONDecoder().decode(TeamRef.self, from: Data(#"{"name":"Inter Milan","short":"INT"}"#.utf8))
        #expect(inter.label == "Inter Milan")
        let dnf = try JSONDecoder().decode(RaceResult.self, from: Data(#"{"driver":"Lando Norris","gap":"Collision"}"#.utf8))
        #expect(!dnf.finished)
        #expect(dnf.id == "--Lando Norris", "a retirement has no position and must not collide with one that does")
    }

    @Test("a race carries its country's flag and the weekend's timetable")
    func racesCarryFlagAndSessions() throws {
        let board = try ScoreboardDecoder.make().decode(Scoreboard.self, from: Self.sample("sample-race"))
        let races = Day.allCases.flatMap { board.groups(for: $0) }.flatMap(\.events).filter { $0.kind == .race }
        #expect(!races.isEmpty)
        for race in races {
            #expect(race.flag?.isEmpty == false, "\(race.name ?? race.id) has a flag")
            let sessions = try #require(race.sessions)
            #expect(sessions.contains { $0.kind == "race" }, "\(race.name ?? race.id) lists the race itself")
            #expect(sessions == sessions.sorted { $0.start < $1.start }, "in the order of the weekend")
        }
    }

    @Test("a table read as numbers has a cell per column, and its cuts fall inside it")
    func tablesLineUp() throws {
        let bundle = try ScoreboardDecoder.make().decode(StandingsBundle.self, from: Self.sample("sample-standings"))
        for (key, standings) in bundle.standings {
            // A team sport's table is read as columns; a table of people —
            // drivers, riders, players — is a list with a number beside each.
            let people = key.hasPrefix("f1:") || key.hasPrefix("motogp:") || key.hasPrefix("tennis:")
            for table in standings.tables {
                #expect((table.columns == nil) == people, "\(key) \(table.id)")
                guard let columns = table.columns else { continue }
                for row in table.rows {
                    #expect(row.cells?.count == columns.count, "\(key) \(row.name)")
                }
                for line in table.lines ?? [] {
                    #expect(line.after >= 1 && line.after < table.rows.count, "\(key): a cut after row \(line.after) is inside the table")
                }
                for zone in table.legend ?? [] {
                    #expect(zone.from <= zone.to && zone.to <= table.rows.count, "\(key): \(zone.key)")
                }
            }
        }
        let nfl = try #require(bundle.standings["nfl:4391"])
        #expect(nfl.tables.map(\.id) == ["AFC", "NFC"])
        #expect(nfl.tables[0].rows.allSatisfy { $0.section != nil }, "a conference is read division by division")
        #expect(nfl.tables[0].lines == nil, "and has no cut lines through its divisions")
    }

    @Test("a weekend's sessions are read by the day they fall on")
    func sessionsByDay() throws {
        let json = #"""
        {"id":"motogp:x","sport":"motogp","kind":"race","start":"2026-09-20T12:00:00Z","status":{"state":"scheduled"},
         "name":"Grand Prix of Austria","sessions":[
           {"kind":"qualifying","name":"Qualifying","start":"2026-09-19T08:50:00Z"},
           {"kind":"sprint","name":"Sprint","start":"2026-09-19T13:00:00Z"},
           {"kind":"race","name":"Race","start":"2026-09-20T12:00:00Z"}]}
        """#
        let race = try ScoreboardDecoder.make().decode(Event.self, from: Data(json.utf8))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let saturday = Date(timeIntervalSince1970: 1_789_812_000) // 2026-09-19T10:00Z
        #expect(race.sessions(on: .today, now: saturday, calendar: utc).map(\.kind) == ["qualifying", "sprint"], "Saturday: qualifying and the sprint")
        #expect(race.sessions(on: .yesterday, now: saturday, calendar: utc).isEmpty)
        #expect(race.sessions(on: .upcoming, now: saturday, calendar: utc).map(\.kind) == ["race"], "upcoming: what is left from tomorrow on")
        #expect(race.sessions(on: .ahead(1), now: saturday, calendar: utc).map(\.kind) == ["race"], "the strip's tomorrow: Sunday's race")
        #expect(race.sessions(on: .ahead(2), now: saturday, calendar: utc).isEmpty)
        let friday = saturday.addingTimeInterval(-86_400)
        #expect(race.sessions(on: .ahead(1), now: friday, calendar: utc).map(\.kind) == ["qualifying", "sprint"], "Friday's tomorrow: Saturday's sessions alone")
        let sunday = saturday.addingTimeInterval(86_400)
        #expect(race.sessions(on: .today, now: sunday, calendar: utc).map(\.kind) == ["race"])
        #expect(race.sessions(on: .yesterday, now: sunday, calendar: utc).map(\.kind) == ["qualifying", "sprint"])
    }

    @Test("qualifying and the sprint, once run, stand in for the race on their day")
    func sessionResultsByDay() throws {
        let board = try ScoreboardDecoder.make().decode(Scoreboard.self, from: Self.sample("sample-race"))
        let today = board.groups(for: .today).flatMap(\.events).filter { $0.kind == .race }
        let f1 = try #require(today.first { $0.sport == "f1" })
        let grid = try #require(f1.startingGrid)
        #expect(grid.prefix(3).map(\.time) == ["1:35.130", "1:35.428", "1:35.558"], "the front row with its laps")
        #expect(grid.map(\.pos) == grid.indices.map { $0 + 1 }, "every car has its slot")
        #expect(f1.latestSessionResult(on: .today, now: board.generatedAt)?.kind == "qualifying")
        #expect(f1.latestSessionResult(on: .upcoming, now: board.generatedAt) == nil, "nothing is classified tomorrow")
        #expect(f1.sprintResults == nil, "a weekend without a sprint has none")
        let motogp = try #require(today.first { $0.sport == "motogp" })
        #expect(motogp.latestSessionResult(on: .today, now: board.generatedAt)?.kind == "sprint", "the sprint ran after qualifying")
        #expect(motogp.sprintResults?.first?.points == 12)
        #expect(motogp.startingGrid?.count == 22, "Q2's twelve and the rest of Q1")
    }

    @Test("tennis matches fall into runs by tournament, each once, in order of appearance")
    func tennisRunsByTournament() throws {
        let json = """
        [{"id":"1","sport":"tennis","kind":"match","start":"2026-09-28T03:00:00Z","status":{"state":"scheduled"},"competition":{"name":"Beijing","flag":"🇨🇳","tier":"WTA 1000","surface":"hard"}},
         {"id":"2","sport":"tennis","kind":"match","start":"2026-09-28T04:00:00Z","status":{"state":"scheduled"},"competition":{"name":"Tokyo","flag":"🇯🇵"}},
         {"id":"3","sport":"tennis","kind":"match","start":"2026-09-28T05:00:00Z","status":{"state":"scheduled"},"competition":{"name":"Beijing","flag":"🇨🇳"}},
         {"id":"4","sport":"tennis","kind":"match","start":"2026-09-28T06:00:00Z","status":{"state":"scheduled"}}]
        """
        let events = try ScoreboardDecoder.make().decode([Event].self, from: Data(json.utf8))
        let runs = events.byCompetition()
        #expect(runs.map { $0.competition?.name } == ["Beijing", "Tokyo", nil])
        #expect(runs[0].events.map(\.id) == ["1", "3"], "Beijing's matches together")
        #expect(runs[0].competition?.tier == "WTA 1000")
    }

    @Test("a game's page decodes what the proxy sends, parts missing or not")
    func gameDetailDecodes() throws {
        let json = """
        {"id":"nfl:tsdb:1","venue":"Highmark Stadium","city":"Orchard Park, NY",
         "periods":{"labels":["1","2","3","4"],"home":[0,10,0,14],"away":[10,0,3,3]},
         "stats":[{"id":"possession","home":58,"away":42},{"id":"shots","home":12,"away":9}],
         "timeline":[{"minute":63,"side":"home","kind":"ownGoal","player":"Martínez"}],
         "records":{"home":"3-0","away":"0-3"}}
        """
        let d = try ScoreboardDecoder.make().decode(GameDetail.self, from: Data(json.utf8))
        #expect(d.periods?.home.reduce(0, +) == 24)
        #expect(d.stats.first?.isPercent == true && d.stats.last?.isPercent == false)
        #expect(d.timeline.first?.isHome == true)
        #expect(d.records?.away == "0-3")
        let bare = try ScoreboardDecoder.make().decode(GameDetail.self, from: Data(#"{"stats":[],"timeline":[]}"#.utf8))
        #expect(bare.periods == nil && bare.venue == nil)
    }

    @Test("a launch argument's choices are tried in turn, by state, sport and competition")
    @MainActor
    func launchRequestPicksTheFirstChoiceOnTheBoard() throws {
        let board = try ScoreboardDecoder.make().decode(Scoreboard.self, from: Self.sample("sample-scoreboard"))
        let nfl = try #require(LaunchRequest.game("live:cricket|scheduled:nfl:4391", in: board), "no cricket: the NFL game")
        #expect(nfl.sport == "nfl")
        #expect(LaunchRequest.game("scheduled:nfl:4328", in: board) == nil, "the NFL's games are not the Premier League's")
        #expect(LaunchRequest.game("final:cricket", in: board) == nil)

        let races = try ScoreboardDecoder.make().decode(Scoreboard.self, from: Self.sample("sample-race"))
        let raced = try #require(LaunchRequest.race("nascar|f1", in: races), "no NASCAR: the Formula 1 weekend")
        #expect(raced.sport == "f1" && !(raced.results ?? []).isEmpty, "the one with a result")
        #expect(LaunchRequest.race("f1:next", in: races)?.status.state == .scheduled)
        #expect(LaunchRequest.race("nascar", in: races) == nil)
    }
}

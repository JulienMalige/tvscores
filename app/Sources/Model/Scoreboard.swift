import Foundation

/// Mirrors the proxy's `/v1/scoreboard` JSON. See proxy/src/model.js.
struct Scoreboard: Decodable, Equatable {
    let generatedAt: Date
    let tz: String
    let stale: [String: Bool]
    let live: Int
    /// Every competition we follow, playing this week or not. The day buckets
    /// only carry what has fixtures, so this is what the menu is built from.
    let leagues: [LeagueSummary]
    /// The apps the games' `watchOn` points at, by key (How to Watch).
    let apps: [String: WatchApp]?
    let days: Days

    struct Days: Decodable, Equatable {
        let yesterday: [LeagueGroup]
        let today: [LeagueGroup]
        let upcoming: [LeagueGroup]
    }

    func groups(for day: Day, calendar: Calendar = .current) -> [LeagueGroup] {
        switch day {
        case .yesterday: return days.yesterday
        case .today: return days.today
        case .upcoming: return days.upcoming
        case .ahead(let n):
            // One day of Upcoming, by the viewer's calendar from the board's
            // own clock: a game on it, or a race weekend with a session on it.
            guard let date = calendar.date(byAdding: .day, value: n, to: calendar.startOfDay(for: generatedAt)) else { return [] }
            return days.upcoming.compactMap { group in
                let events = group.events.filter { event in
                    ([event.start] + (event.sessions ?? []).map(\.start)).contains { calendar.isDate($0, inSameDayAs: date) }
                }
                return events.isEmpty ? nil : group.with(events: events)
            }
        }
    }

    var isStale: Bool { stale.values.contains(true) }

    /// The first day of the strip from today on where `keep` finds games:
    /// a competition's page opened on games rather than an empty day.
    func firstDay(where keep: (LeagueGroup) -> Bool, calendar: Calendar = .current) -> Day? {
        Day.strip.dropFirst().first { groups(for: $0, calendar: calendar).contains(where: keep) }
    }

    /// The start of a day of the strip, by the board's clock.
    func date(of day: Day, calendar: Calendar = .current) -> Date? {
        guard let offset = day.offset else { return nil }
        return calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: generatedAt))
    }
}

/// A day of games, picked from the strip on every page with games:
/// yesterday, today and each of the next seven (Julien, 2026-11-29, from
/// Flashscore's, then "the same bar on all pages"). Upcoming is the proxy's
/// bucket of the coming week, which the days ahead are cut from.
enum Day: Hashable, Identifiable {
    case yesterday, today, upcoming
    /// One day of the coming week: 1 is tomorrow.
    case ahead(Int)

    /// The proxy's three buckets, every game once.
    static let allCases: [Day] = [.yesterday, .today, .upcoming]
    /// Home's and My Teams' strip: as far ahead as the proxy's Upcoming
    /// looks (`upcomingDays` in proxy/src/config.js).
    static let strip: [Day] = [.yesterday, .today] + (1...7).map(Day.ahead)

    var id: String { rawValue }

    /// For the launch arguments and usage events: "today+3" for a day ahead.
    var rawValue: String {
        switch self {
        case .yesterday: "yesterday"
        case .today: "today"
        case .upcoming: "upcoming"
        case .ahead(let n): "today+\(n)"
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case "yesterday": self = .yesterday
        case "today": self = .today
        case "upcoming": self = .upcoming
        default:
            guard rawValue.hasPrefix("today+"), let n = Int(rawValue.dropFirst(6)), (1...7).contains(n) else { return nil }
            self = .ahead(n)
        }
    }

    /// Days from today: -1 for yesterday; nil for the Upcoming bucket.
    var offset: Int? {
        switch self {
        case .yesterday: -1
        case .today: 0
        case .upcoming: nil
        case .ahead(let n): n
        }
    }

    var isAhead: Bool { if case .ahead = self { true } else { false } }

    /// The same day on the strip: Upcoming starts tomorrow.
    var onStrip: Day { self == .upcoming ? .ahead(1) : self }
}

struct LeagueGroup: Decodable, Identifiable, Equatable {
    let sport: String
    let league: League
    let events: [Event]
    var id: String { "\(sport):\(league.id.raw)" }

    /// The same competition with other games: a day's share of them, or
    /// what is left once Home's My Teams has taken its own.
    func with(events: [Event]) -> LeagueGroup {
        LeagueGroup(sport: sport, league: league, events: events)
    }
}

extension [LeagueGroup] {
    /// The groups without these games, and without a group left empty.
    func without(_ ids: Set<String>) -> [LeagueGroup] {
        guard !ids.isEmpty else { return self }
        return compactMap { group in
            let rest = group.events.filter { !ids.contains($0.id) }
            return rest.isEmpty ? nil : group.with(events: rest)
        }
    }
}

/// League ids are numbers for API-Sports and strings for NBA ("standard") and F1.
struct FlexibleID: Decodable, Hashable {
    let raw: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { raw = String(i) } else { raw = try c.decode(String.self) }
    }
}

/// Hashable by identity so a row can be a navigation value.
extension Event: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct Event: Decodable, Identifiable, Equatable {
    let id: String
    let sport: String
    let kind: Kind
    let start: Date
    let round: String?
    let status: Status
    // match
    let home: TeamRef?
    let away: TeamRef?
    let score: Score?
    /// The tournament a tennis match belongs to.
    let competition: Competition?
    /// Each side's record from its table, for a game to come: "1-2".
    let records: GameDetail.Records?
    /// The channels it is on in the proxy's country: "Canal+", "beIN Sports 1".
    let broadcasts: [String]?
    /// The same by country, "FR", "US", "BR"; `broadcasts` is France's,
    /// kept for builds before 36.
    let broadcastsBy: [String: [String]]?
    /// The apps that can show it, by country: keys into the board's `apps`.
    let watchOn: [String: [String]]?
    // race
    let name: String?
    let circuit: String?
    let country: String?
    /// The country's flag, for a race.
    let flag: String?
    /// The weekend's timetable — qualifying, sprint, race — for a race.
    let sessions: [Session]?
    let results: [RaceResult]?
    /// Qualifying and the sprint once each is classified, before the race is.
    let sessionResults: [SessionResult]?

    enum Kind: String, Decodable, Equatable { case match, race }
}

struct Status: Decodable, Equatable {
    let state: State
    let clock: String?
    let detail: String?
    /// Short English token from the proxy (e.g. "Interrupted"), localised by the app.
    let note: String?

    enum State: String, Decodable, Equatable {
        case scheduled, live, final, other
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = State(rawValue: raw) ?? .other
        }
    }
}

struct TeamRef: Decodable, Equatable {
    let name: String
    let short: String
    let nick: String?
    let logo: URL?
    let photo: URL?
    let flag: String?
    /// The proxy's name for it, "football:paris-saint-germain": what My Teams keeps.
    let key: String?
    /// What the row shows under the badge: nickname for US teams, club name otherwise.
    var label: String { nick ?? name }
}

struct Score: Decodable, Equatable {
    let home: Int?
    let away: Int?
    /// Tennis: the games of each set, [home, away] — [[6, 2], [6, 3]].
    let sets: [[Int]]?
    /// Tennis: "home" or "away", from the feed — a player who retires can
    /// be ahead on sets and still lose.
    let winner: String?
}

struct RaceResult: Decodable, Identifiable, Equatable {
    /// Missing for a driver who did not finish: there is no position to show.
    let pos: Int?
    let driver: String
    let code: String?
    let nationality: String?
    let flag: String?
    let team: String?
    let teamColor: String?
    let gap: String?
    /// A qualifying lap: "1:35.130". Absent from a race or a sprint.
    let time: String?
    let photo: URL?
    let grid: Int?
    let points: Int?
    let laps: Int?
    let fastestLap: Bool?
    var id: String { "\(pos.map { String($0) } ?? "-")-\(driver)" }
    var finished: Bool { pos != nil }
}

enum ScoreboardDecoder {
    static func make() -> JSONDecoder {
        let d = JSONDecoder()
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = withFrac.date(from: s) ?? plain.date(from: s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(s)"))
        }
        return d
    }
}

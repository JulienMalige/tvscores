import Foundation
import Testing
@testable import TVScores

/// Kickoff reminders: which games ring, what a bell rung changes, and what
/// the proxy is told.
@Suite("Reminders")
@MainActor
struct RemindersTests {
    private static let now = Date(timeIntervalSince1970: 1_797_000_000) // 2026-12-12

    private static func defaults() -> UserDefaults {
        UserDefaults(suiteName: "reminders-\(UUID().uuidString)")!
    }

    private static func event(_ json: String) throws -> Event {
        try ScoreboardDecoder.make().decode(Event.self, from: Data(json.utf8))
    }

    /// A football game `hours` after `now`, in that state.
    private static func game(_ id: String, home: String, hours: Double = 2, state: String = "scheduled") throws -> Event {
        let start = ISO8601DateFormatter().string(from: now.addingTimeInterval(hours * 3600))
        return try event(#"{"id":"\#(id)","sport":"football","kind":"match","start":"\#(start)","status":{"state":"\#(state)"},"home":{"name":"\#(home)","short":"H"},"away":{"name":"Lens","short":"A"}}"#)
    }

    private static func setUp() -> (Reminders, Favourites, UserDefaults) {
        let defaults = defaults()
        let favourites = Favourites(defaults: defaults, cloud: nil)
        favourites.toggle("football:paris-saint-germain", name: "Paris Saint-Germain")
        return (Reminders(defaults: defaults, cloud: nil, favourites: favourites, now: now), favourites, defaults)
    }

    @Test("a game of a followed side rings by default, any other does not")
    func followedGamesRing() throws {
        let (reminders, _, _) = Self.setUp()
        #expect(reminders.isReminding(try Self.game("1", home: "Paris Saint-Germain")))
        #expect(!reminders.isReminding(try Self.game("2", home: "Brest")))
    }

    @Test("ringing a followed game silences it; ringing again goes back to My Teams' default, with no choice kept")
    func silencingAFollowedGame() throws {
        let (reminders, _, _) = Self.setUp()
        let psg = try Self.game("1", home: "Paris Saint-Germain")
        reminders.ring(psg)
        #expect(!reminders.isReminding(psg))
        #expect(reminders.choices["1"]?.on == false)
        reminders.ring(psg)
        #expect(reminders.isReminding(psg))
        #expect(reminders.choices.isEmpty)
    }

    @Test("a bell rung on any other game is kept, and comes back on the next launch")
    func ringingAnotherGame() throws {
        let (reminders, favourites, defaults) = Self.setUp()
        let brest = try Self.game("2", home: "Brest")
        reminders.ring(brest)
        #expect(reminders.isReminding(brest))
        let again = Reminders(defaults: defaults, cloud: nil, favourites: favourites, now: Self.now)
        #expect(again.isReminding(brest))
        #expect(again.choices["2"]?.start == brest.start)
    }

    @Test("a choice is let go a day after its game")
    func oldChoicesGo() throws {
        let (reminders, favourites, defaults) = Self.setUp()
        reminders.ring(try Self.game("2", home: "Brest", hours: -30))
        reminders.ring(try Self.game("3", home: "Brest", hours: -2))
        let later = Reminders(defaults: defaults, cloud: nil, favourites: favourites, now: Self.now)
        #expect(later.choices.keys.sorted() == ["3"])
    }

    @Test("the proxy is told the followed keys and every bell rung not yet let go, a kickoff moved later included")
    func subscription() throws {
        let (reminders, favourites, _) = Self.setUp()
        favourites.toggle("f1:k-antonelli", name: "K. Antonelli")
        reminders.ring(try Self.game("1", home: "Paris Saint-Germain"))
        reminders.ring(try Self.game("2", home: "Brest"))
        reminders.ring(try Self.game("3", home: "Brest", hours: -1))
        let body = reminders.subscription(token: "ab", countries: ["FR"], names: ["Six Nations Championship": "Tournoi des Six Nations"])
        #expect(body == Reminders.Subscription(token: "ab", follow: ["f1:k-antonelli", "football:paris-saint-germain"],
                                               on: ["2", "3"], off: ["1"], countries: ["FR"],
                                               names: ["Six Nations Championship": "Tournoi des Six Nations"]))
    }

    @Test("a phone's entry in iCloud carries what another device needs to send its reminders")
    func phoneEntry() {
        let phone = Reminders.Phone(token: "ab", countries: ["FR", "BR"], names: ["Rugby World Cup": "Coupe du monde de rugby"], at: Self.now)
        #expect(Reminders.Phone(phone.plist) == phone)
        #expect(Reminders.Phone(["countries": ["FR"]]) == nil, "no token, no phone")
    }

    @Test("a bell is for what is still to start: a game before kickoff, a race weekend before its race")
    func whatCanRing() throws {
        #expect(Reminders.isAhead(try Self.game("1", home: "Brest"), now: Self.now))
        #expect(!Reminders.isAhead(try Self.game("1", home: "Brest", state: "live"), now: Self.now))
        #expect(!Reminders.isAhead(try Self.game("1", home: "Brest", hours: -1), now: Self.now), "its time gone by, whatever the feed says")
        let raceStart = ISO8601DateFormatter().string(from: Self.now.addingTimeInterval(86400))
        let weekend = try Self.event(#"{"id":"r","sport":"f1","kind":"race","start":"2026-12-11T10:00:00Z","status":{"state":"live"},"sessions":[{"kind":"race","name":"Race","start":"\#(raceStart)"}]}"#)
        #expect(Reminders.isAhead(weekend, now: Self.now), "qualifying under way, the race to come")
        #expect(Reminders.start(of: weekend) == ISO8601DateFormatter().date(from: raceStart))
        let over = try Self.event(#"{"id":"r","sport":"f1","kind":"race","start":"2026-12-11T10:00:00Z","status":{"state":"final"}}"#)
        #expect(!Reminders.isAhead(over, now: Self.now))
        let calledOff = try Self.event(#"{"id":"r","sport":"f1","kind":"race","start":"\#(raceStart)","status":{"state":"other","detail":"Cancelled"}}"#)
        #expect(!Reminders.isAhead(calledOff, now: Self.now), "a race called off")
    }

    @Test("the television shows no bell until a phone of the viewer's takes reminders")
    func televisionWaitsForAPhone() throws {
        let (reminders, _, _) = Self.setUp()
        #expect(!reminders.phoneListens)
        #expect(!reminders.shows(try Self.game("1", home: "Paris Saint-Germain"), now: Self.now))
    }

    @Test("a phone lights a bell only with leave to notify; a tap turns it over then, asks before, and shows the way to Settings once iOS asks no more")
    func leave() {
        #expect(Reminders.lit(reminding: true, leave: .given, elsewhere: false))
        #expect(!Reminders.lit(reminding: false, leave: .given, elsewhere: false))
        #expect(!Reminders.lit(reminding: true, leave: .unasked, elsewhere: false), "no reminder can come yet")
        #expect(!Reminders.lit(reminding: true, leave: .refused, elsewhere: false))
        #expect(Reminders.tap(.given, elsewhere: false) == .turn)
        #expect(Reminders.tap(.unasked, elsewhere: false) == .ask, "at each tap, while iOS may still ask")
        #expect(Reminders.tap(.refused, elsewhere: false) == .explain)
    }

    @Test("while another phone of the viewer's takes reminders, a phone without leave lights and sets its bells as the television does")
    func anotherPhone() {
        #expect(Reminders.lit(reminding: true, leave: .refused, elsewhere: true))
        #expect(Reminders.lit(reminding: true, leave: .unasked, elsewhere: true))
        #expect(!Reminders.lit(reminding: false, leave: .refused, elsewhere: true))
        #expect(Reminders.tap(.refused, elsewhere: true) == .turn, "set for that phone, no word about Settings")
        #expect(Reminders.tap(.unasked, elsewhere: true) == .turn)
        // Its own entry is not another phone, nor one with its token (an
        // earlier install of the app on it), nor none at all.
        #expect(Reminders.othersListen(["remind.device.A": "a", "remind.device.B": "b"], besides: "A", token: "a"))
        #expect(!Reminders.othersListen(["remind.device.A": "a"], besides: "A", token: "a"))
        #expect(!Reminders.othersListen(["remind.device.B": "a"], besides: "A", token: "a"), "deleted and installed again")
        #expect(!Reminders.othersListen([:], besides: "A", token: "a"))
        #expect(Reminders.othersListen(["remind.device.A": "a"], besides: nil, token: nil))
    }

    @Test("a reset launch forgets the bells and turns the switch back on")
    func resetForgets() throws {
        let (reminders, favourites, defaults) = Self.setUp()
        reminders.ring(try Self.game("2", home: "Brest"))
        reminders.setEnabled(false)
        Reminders.resetIfAsked(defaults, arguments: ["-TVScoresReset"])
        let fresh = Reminders(defaults: defaults, cloud: nil, favourites: favourites, now: Self.now)
        #expect(fresh.choices.isEmpty)
        #expect(fresh.enabled)
    }

    @Test("the words of the push are in all four languages, with the proxy's three blanks")
    func pushWords() throws {
        for code in LanguageChoice.codes {
            let bundle = try #require(Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)))
            for (key, blanks) in [("reminder.body", 2), ("reminder.bodyChannel", 3)] {
                let words = bundle.localizedString(forKey: key, value: nil, table: nil)
                #expect(words != key, "\(key) in \(code)")
                for n in 1...blanks { #expect(words.contains("%\(n)$@"), "\(key) in \(code) has blank \(n)") }
            }
        }
    }
}

import Foundation
import Observation

/// Kickoff reminders (docs/roadmap.md §4; Julien, 2026-12-13): a notification
/// on the iPhone or the iPad 15 minutes before a game starts, sent by the
/// proxy through Apple's push service so that it comes with the app closed
/// (`proxy/src/reminders.js`; the phone's side is `PushRegistration`).
///
/// Every game of a followed side, and every race of a followed driver's or
/// rider's series, is reminded by default; any other game once its bell is
/// rung. A bell rung against that default is a choice of its own, kept on
/// the device and in the viewer's iCloud, one entry a game ("bell.<id>"),
/// so a bell rung on the Apple TV, which shows no notifications, reaches
/// the iPhone. A choice is let go a day after its game.
///
/// Settings' switch turns reminders off on one iPhone or iPad. The
/// television shows its bells only once a phone of the same iCloud has said
/// it takes reminders ("remind.phone"): a household with no phone has no
/// bell that would ring nowhere.
@MainActor
@Observable
final class Reminders {
    static let shared = Reminders(cloud: Favourites.usesCloud() ? .default : nil)

    static let choicesKey = "reminders.games"
    static let enabledKey = "reminders.enabled"
    /// iCloud: whether a phone of this viewer takes reminders.
    static let phoneKey = "remind.phone"
    private static let cloudPrefix = "bell."
    /// A choice outlives its game by this much, then goes.
    static let keep: TimeInterval = 86400
    /// `-TVScoresReminders`: a television that behaves as if a phone took
    /// them, for the flows and CI's pictures.
    private static let asIfListening = ProcessInfo.processInfo.arguments.contains("-TVScoresReminders")

    /// A bell rung against what My Teams would do: on for a game of no
    /// followed side, off for one of a followed side.
    struct Choice: Equatable {
        let on: Bool
        /// When the game starts, to let the choice go after it.
        let start: Date

        init(on: Bool, start: Date) {
            self.on = on
            self.start = start
        }

        init?(_ plist: Any?) {
            guard let dict = plist as? [String: Any], let on = dict["on"] as? Bool, let start = dict["start"] as? Double else { return nil }
            self.init(on: on, start: Date(timeIntervalSince1970: start))
        }

        var plist: [String: Any] { ["on": on, "start": start.timeIntervalSince1970] }
    }

    /// Game id → the bell rung on it.
    private(set) var choices: [String: Choice]
    /// This device's switch in Settings; on until turned off.
    private(set) var enabled: Bool
    /// Whether a phone of the viewer's takes reminders: the television's bells show then.
    private(set) var phoneListens: Bool
    /// A game a tapped reminder asks to open, until the page it opens on takes it.
    var opening: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cloud: NSUbiquitousKeyValueStore?
    @ObservationIgnored private let favourites: Favourites

    /// `favourites`: the viewer's, unless a test hands in its own.
    init(defaults: UserDefaults = .standard, cloud: NSUbiquitousKeyValueStore? = nil, favourites: Favourites? = nil, now: Date = .now) {
        self.defaults = defaults
        self.cloud = cloud
        self.favourites = favourites ?? .shared
        let kept = (defaults.dictionary(forKey: Self.choicesKey) ?? [:]).compactMapValues(Choice.init)
        choices = kept
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        phoneListens = Self.asIfListening || cloud?.bool(forKey: Self.phoneKey) == true
        guard let cloud else { prune(now: now); return }
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: cloud, queue: .main) { [weak self] note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            MainActor.assumeIsolated { self?.takeCloud(keys) }
        }
        takeCloud(nil)
        prune(now: now)
    }

    /// `-TVScoresReset` forgets the bells rung and turns the switch back on,
    /// as it does the other choices (the flows, CI's pictures).
    static func resetIfAsked(_ defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) {
        guard arguments.contains("-TVScoresReset") else { return }
        defaults.removeObject(forKey: choicesKey)
        defaults.removeObject(forKey: enabledKey)
    }

    /// When a game counts as started for its reminder: a race weekend's race, a game's kickoff.
    static func start(of event: Event) -> Date {
        event.kind == .race ? event.sessions?.first { $0.kind == "race" }?.start ?? event.start : event.start
    }

    /// A game or race still to start, which a reminder could be for.
    static func isAhead(_ event: Event, now: Date = .now) -> Bool {
        let started = event.kind == .race ? event.status.state == .final : event.status.state != .scheduled
        return !started && start(of: event) > now
    }

    /// Whether its reminder goes: the bell rung on it, else whether a side
    /// of it, or its series for a race, is followed.
    func isReminding(_ event: Event) -> Bool {
        choices[event.id]?.on ?? favourites.follows(event)
    }

    /// Whether this game shows a bell here: one to come, on a phone with
    /// reminders on, or on a television whose viewer has such a phone.
    func shows(_ event: Event, now: Date = .now) -> Bool {
        #if os(tvOS)
        let here = phoneListens
        #else
        let here = enabled
        #endif
        return here && Self.isAhead(event, now: now)
    }

    /// The bell turned over: what it says now becomes the game's own
    /// choice, or no choice when that is what My Teams would do anyway.
    func ring(_ event: Event) {
        let was = isReminding(event)
        let next = !was
        choices[event.id] = next == favourites.follows(event) ? nil : Choice(on: next, start: Self.start(of: event))
        defaults.set(choices.mapValues(\.plist), forKey: Self.choicesKey)
        let entry = Self.cloudPrefix + event.id
        if let choice = choices[event.id] { cloud?.set(choice.plist, forKey: entry) } else { cloud?.removeObject(forKey: entry) }
        Analytics.shared.settingChanged("reminder", item: event.id, from: was ? "on" : "off", to: next ? "on" : "off")
    }

    /// Settings' switch, for this device alone.
    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        defaults.set(on, forKey: Self.enabledKey)
        Analytics.shared.settingChanged("reminders", from: on ? "off" : "on", to: on ? "on" : "off")
    }

    /// A phone says whether it takes reminders, for the television's bells.
    func announce(_ listening: Bool) {
        guard cloud?.bool(forKey: Self.phoneKey) != listening else { return }
        cloud?.set(listening, forKey: Self.phoneKey)
    }

    /// What the proxy is told: the followed, and the bells rung on games to come.
    func subscription(token: String, countries: [String], now: Date = .now) -> Subscription {
        let ahead = choices.filter { $0.value.start > now }
        return Subscription(token: token,
                            follow: favourites.followed.keys.sorted(),
                            on: ahead.filter(\.value.on).keys.sorted(),
                            off: ahead.filter { !$0.value.on }.keys.sorted(),
                            countries: countries)
    }

    /// The body of `PUT /v1/reminders`.
    struct Subscription: Encodable, Equatable {
        let token: String
        let follow: [String]
        let on: [String]
        let off: [String]
        let countries: [String]
    }

    /// Choices whose game is a day gone.
    private func prune(now: Date) {
        let old = choices.filter { now.timeIntervalSince($0.value.start) > Self.keep }.keys
        guard !old.isEmpty else { return }
        for id in old {
            choices[id] = nil
            cloud?.removeObject(forKey: Self.cloudPrefix + id)
        }
        defaults.set(choices.mapValues(\.plist), forKey: Self.choicesKey)
    }

    /// iCloud's bells into the list: all of them at launch, which only add;
    /// then the ones another device changed, which add or remove.
    private func takeCloud(_ changed: [String]?) {
        guard let cloud else { return }
        let listens = Self.asIfListening || cloud.bool(forKey: Self.phoneKey)
        if listens != phoneListens { phoneListens = listens }
        var next = choices
        if let changed {
            for entry in changed where entry.hasPrefix(Self.cloudPrefix) {
                next[String(entry.dropFirst(Self.cloudPrefix.count))] = Choice(cloud.object(forKey: entry))
            }
        } else {
            for (entry, value) in cloud.dictionaryRepresentation where entry.hasPrefix(Self.cloudPrefix) {
                if let choice = Choice(value) { next[String(entry.dropFirst(Self.cloudPrefix.count))] = choice }
            }
        }
        guard next != choices else { return }
        choices = next
        defaults.set(next.mapValues(\.plist), forKey: Self.choicesKey)
    }
}

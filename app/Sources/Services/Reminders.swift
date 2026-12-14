import Foundation
import Observation

/// Kickoff reminders (docs/roadmap.md §4; Julien, 2026-12-13): a notification
/// on the iPhone or the iPad 15 minutes before a game starts, sent by the
/// proxy through Apple's push service so that it comes with the app closed
/// (`proxy/src/reminders.js`; what the proxy is told is `ReminderSync`'s).
///
/// Every game of a followed side, and every race of a followed driver's or
/// rider's series, is reminded by default; any other game once its bell is
/// rung. A bell rung against that default is a choice of its own, kept on
/// the device and in the viewer's iCloud, one entry a game ("bell.<id>"),
/// so a bell rung on the Apple TV, which shows no notifications, reaches
/// the iPhone. A choice is let go a day after its game.
///
/// Settings' switch turns reminders off on one iPhone or iPad. Each phone
/// that takes them keeps an entry in the viewer's iCloud (`Phone`), from
/// which any of their devices tells the proxy a change made there
/// (`ReminderSync`). The television shows its bells only while there is
/// one: a household with no phone has no bell that would ring nowhere.
@MainActor
@Observable
final class Reminders {
    static let shared = Reminders(cloud: Favourites.usesCloud() ? .default : nil)

    static let choicesKey = "reminders.games"
    static let enabledKey = "reminders.enabled"
    private static let cloudPrefix = "bell."
    /// iCloud: one entry for each phone that takes reminders.
    private static let phonePrefix = "remind.device."
    /// A phone that has not said so in this long is let go: the proxy forgets it too.
    static let phoneKeep: TimeInterval = 180 * 86400
    /// A choice outlives its game by this much, then goes.
    static let keep: TimeInterval = 86400
    /// `-TVScoresReminders`, for the flows and CI's pictures: a television
    /// that behaves as if a phone took them, a phone as if notifications
    /// were allowed (`PushRegistration.leave`).
    static let asIfListening = ProcessInfo.processInfo.arguments.contains("-TVScoresReminders")

    /// Game id → the bell rung on it.
    private(set) var choices: [String: Choice]
    /// This device's switch in Settings; on until turned off.
    private(set) var enabled: Bool
    /// The viewer's phones that take reminders, by their iCloud entry.
    private(set) var phones: [String: Phone] = [:]
    /// A game a tapped reminder asks to open, until the page it opens on takes it (`open`).
    private(set) var opening: String?
    /// When it was tapped: a board fetched after that without the game lets it go.
    @ObservationIgnored private(set) var openingSince = Date.distantPast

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
    /// A race weekend is under way before its race, and one called off ("other") is no longer ahead.
    static func isAhead(_ event: Event, now: Date = .now) -> Bool {
        let gone = event.kind == .race ? [.final, .other].contains(event.status.state) : event.status.state != .scheduled
        return !gone && start(of: event) > now
    }

    /// Whether a phone of the viewer's takes reminders: the television's bells show then.
    var phoneListens: Bool { Self.asIfListening || !phones.isEmpty }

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

    /// A tapped reminder's game, for the page to open.
    func open(_ id: String?) {
        openingSince = .now
        opening = id
    }

    /// This phone's entry, named by the device's own id for the app (which
    /// a backup does not carry to another phone), nil once it takes
    /// reminders no more. Written again when it changes, and once a day so
    /// it is not taken for gone. An entry with its token under another name
    /// is this phone's own from before the app was deleted and installed
    /// again, which gives it a new id for the app: that one goes. Whether
    /// iCloud held an entry with this token, which the proxy may hold too.
    @discardableResult
    func listen(_ phone: Phone?, as id: String, token: String) -> Bool {
        guard let cloud else { return false }
        let entry = Self.phonePrefix + id, was = phones[entry]
        let earlier = Array(phones.filter { $0.key != entry && $0.value.token == token }.keys)
        for key in earlier {
            phones[key] = nil
            cloud.removeObject(forKey: key)
        }
        let held = !earlier.isEmpty || was?.token == token
        if let phone, let was, was.token == phone.token, was.countries == phone.countries, was.names == phone.names,
           phone.at.timeIntervalSince(was.at) < 86400 { return held }
        guard phone != nil || was != nil else { return held }
        phones[entry] = phone
        if let phone { cloud.set(phone.plist, forKey: entry) } else { cloud.removeObject(forKey: entry) }
        return held
    }

    /// Whether this phone's entry is in iCloud.
    func hasPhone(_ id: String) -> Bool { phones[Self.phonePrefix + id] != nil }

    /// Whether another phone of the viewer's takes reminders: a bell rung
    /// here reaches it through iCloud, whatever this device's own leave.
    func othersListen(besides id: String?, token: String?) -> Bool {
        Self.othersListen(phones.mapValues(\.token), besides: id, token: token)
    }

    /// The same, from the phones' entries, iCloud key to token. One under
    /// this device's name, or with its token (left by an earlier install
    /// of the app on it), is not another phone.
    static func othersListen(_ entries: [String: String], besides id: String?, token: String?) -> Bool {
        entries.contains { $0.key != phonePrefix + (id ?? "") && $0.value != token }
    }

    /// A phone the proxy says Apple called gone: the app has left it.
    func letGo(phoneWith token: String) {
        for (entry, phone) in phones where phone.token == token {
            phones[entry] = nil
            cloud?.removeObject(forKey: entry)
        }
    }

    /// What the proxy is told for one phone: the followed, and every bell
    /// rung not yet let go — a game whose kickoff moved later keeps its own.
    func subscription(token: String, countries: [String], names: [String: String] = [:]) -> Subscription {
        Subscription(token: token,
                     follow: favourites.followed.keys.sorted(),
                     on: choices.filter(\.value.on).keys.sorted(),
                     off: choices.filter { !$0.value.on }.keys.sorted(),
                     countries: countries,
                     names: names)
    }

    /// The body of `PUT` and `PATCH /v1/reminders`.
    struct Subscription: Encodable, Equatable {
        let token: String
        let follow: [String]
        let on: [String]
        let off: [String]
        let countries: [String]
        let names: [String: String]
    }

    /// Choices whose game is a day gone, and phones silent for six months.
    private func prune(now: Date) {
        for (entry, phone) in phones where now.timeIntervalSince(phone.at) > Self.phoneKeep {
            phones[entry] = nil
            cloud?.removeObject(forKey: entry)
        }
        let old = choices.filter { now.timeIntervalSince($0.value.start) > Self.keep }.keys
        guard !old.isEmpty else { return }
        for id in old {
            choices[id] = nil
            cloud?.removeObject(forKey: Self.cloudPrefix + id)
        }
        defaults.set(choices.mapValues(\.plist), forKey: Self.choicesKey)
    }

    /// iCloud's bells into the list: all of them at launch, which only add;
    /// then the ones another device changed, which add or remove. The
    /// phones, all of them each time.
    private func takeCloud(_ changed: [String]?) {
        guard let cloud else { return }
        let entries = cloud.dictionaryRepresentation
        let listening = entries.filter { $0.key.hasPrefix(Self.phonePrefix) }.compactMapValues(Phone.init)
        if listening != phones { phones = listening }
        var next = choices
        if let changed {
            for entry in changed where entry.hasPrefix(Self.cloudPrefix) {
                next[String(entry.dropFirst(Self.cloudPrefix.count))] = Choice(cloud.object(forKey: entry))
            }
        } else {
            for (entry, value) in entries where entry.hasPrefix(Self.cloudPrefix) {
                if let choice = Choice(value) { next[String(entry.dropFirst(Self.cloudPrefix.count))] = choice }
            }
        }
        guard next != choices else { return }
        choices = next
        defaults.set(next.mapValues(\.plist), forKey: Self.choicesKey)
    }
}

import Foundation
import Observation
import UIKit

/// What the proxy holds of the viewer's kickoff reminders (`Reminders`,
/// `proxy/src/reminders.js`), kept up to date from every device of theirs.
///
/// A phone that takes reminders sends its own (`PUT /v1/reminders`): at
/// launch, at each change, and at least once a day while the app is used.
/// Once they are off there, or not allowed, it asks the proxy to forget it
/// (`DELETE`), again at each launch until the proxy has answered. While it
/// takes them it keeps an entry in the viewer's iCloud (`Reminders.Phone`),
/// and from that entry any of their devices, the television first, sends
/// that phone's reminders anew when a bell is rung or a team starred there
/// (`PATCH`), so the change counts though the phone's app sleeps. The proxy
/// takes a `PATCH` only for a phone that subscribed itself, and answers 410
/// for one whose app is gone, which lets its entry go.
///
/// Nothing is sent from the simulator or a launch that sets its own
/// choices (the flows, CI's pictures).
@MainActor
final class ReminderSync {
    static let shared = ReminderSync()

    /// Where the proxy is; nil for a launch that must not reach it.
    private let base: URL?
    private let defaults = UserDefaults.standard
    /// Token → the body last sent for it, and when.
    private static let sentKey = "reminders.sentTo"
    /// This phone's token while the proxy may still hold it against the viewer's wish.
    private static let forgettingKey = "reminders.forgetting"
    /// The same body is sent again after this long, so the proxy knows the phone is still there.
    private static let refresh: TimeInterval = 86400
    private var started = false
    private var generation = 0
    private var sending = false
    private var again = false

    init() {
        if !Analytics.isSimulator, SettingsSync.usesCloud(), case .remote(let url) = ScoreboardSource.resolve() {
            base = url
        } else {
            base = nil
        }
    }

    /// Whether this launch tells the proxy anything.
    var reachesProxy: Bool { base != nil }

    /// At launch: what changed while the app was away, then every change that touches it.
    func start() {
        guard !started, base != nil else { return }
        started = true
        watch()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in ReminderSync.shared.sendSoon() }
        }
        sendSoon()
    }

    private func watch() {
        withObservationTracking {
            _ = Favourites.shared.followed
            _ = Reminders.shared.choices
            _ = Reminders.shared.phones
            #if os(iOS)
            _ = Reminders.shared.enabled
            _ = ChannelChoice.shared.countries
            _ = PushRegistration.shared.authorization
            _ = PushRegistration.shared.token
            #endif
        } onChange: {
            Task { @MainActor in
                ReminderSync.shared.sendSoon()
                ReminderSync.shared.watch()
            }
        }
    }

    /// Once the changes settle; a request already on its way is never cut short.
    func sendSoon() {
        guard base != nil else { return }
        generation += 1
        let mine = generation
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard mine == generation else { return }
            await sendAll()
        }
    }

    private func sendAll() async {
        guard !sending else { again = true; return }
        sending = true
        repeat {
            again = false
            await sendOnce()
        } while again
        sending = false
    }

    private func sendOnce() async {
        let reminders = Reminders.shared
        #if os(iOS)
        let mine = await sendMine()
        #else
        let mine: String? = nil
        #endif
        for phone in reminders.phones.values where phone.token != mine {
            let body = reminders.subscription(token: phone.token, countries: phone.countries, names: phone.names)
            if await send(body, method: "PATCH") == 410 { reminders.letGo(phoneWith: phone.token) }
        }
    }

    #if os(iOS)
    /// This phone's own reminders, or that it wants none. Its token.
    private func sendMine() async -> String? {
        guard let token = PushRegistration.shared.token else { return nil }
        let reminders = Reminders.shared
        guard reminders.enabled, PushRegistration.shared.allowed else {
            reminders.listen(nil)
            await forget(token)
            return token
        }
        let phone = Reminders.Phone(token: token, countries: ChannelChoice.shared.countries, names: CompetitionName.translated, at: .now)
        let body = reminders.subscription(token: token, countries: phone.countries, names: phone.names)
        if await send(body, method: "PUT") == 200 {
            defaults.removeObject(forKey: Self.forgettingKey)
            reminders.listen(phone)
        }
        return token
    }

    /// Told once, and again at each launch until the proxy has answered.
    private func forget(_ token: String) async {
        var sent = defaults.dictionary(forKey: Self.sentKey) ?? [:]
        guard sent[token] != nil || defaults.string(forKey: Self.forgettingKey) == token, let base else { return }
        sent[token] = nil
        defaults.set(sent, forKey: Self.sentKey)
        defaults.set(token, forKey: Self.forgettingKey)
        var request = ScoreboardStore.request(base.appending(path: "v1/reminders"))
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["token": token])
        if let (_, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
            defaults.removeObject(forKey: Self.forgettingKey)
        }
    }
    #endif

    /// A phone's reminders to the proxy, unless the same went less than a
    /// day ago (then 200, as if sent). The proxy's answer; nil when none came.
    private func send(_ body: Reminders.Subscription, method: String) async -> Int? {
        guard let base else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(body) else { return nil }
        var sent = defaults.dictionary(forKey: Self.sentKey) ?? [:]
        if let last = sent[body.token] as? [String: Any], last["body"] as? Data == data,
           let at = last["at"] as? Date, Date.now.timeIntervalSince(at) < Self.refresh { return 200 }
        var request = ScoreboardStore.request(base.appending(path: "v1/reminders"))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        sent = defaults.dictionary(forKey: Self.sentKey) ?? [:]
        sent[body.token] = status == 200 ? ["body": data, "at": Date.now] : nil
        defaults.set(sent, forKey: Self.sentKey)
        return status
    }
}

import Foundation
import Observation
import UIKit

/// What the proxy holds of the viewer's kickoff reminders (`Reminders`,
/// `proxy/src/reminders.js`), kept up to date from every device of theirs.
///
/// A phone that takes reminders sends its own (`PUT /v1/reminders`): at
/// launch, at each change, and again at least hourly while the app is up.
/// Once they are off there, or not allowed, it asks the proxy to forget it
/// (`DELETE`), again until the proxy has answered. While it takes them it
/// keeps an entry in the viewer's iCloud (`Reminders.Phone`), and from that
/// entry any of their devices, the television first, sends that phone's
/// reminders anew when a bell is rung or a team starred there (`PATCH`), so
/// the change counts though the phone's app sleeps. The proxy takes a
/// `PATCH` only for a phone that subscribed itself: it answers 404 for one
/// it does not hold, and 410 for one whose app Apple called gone, and
/// either lets the entry go until the phone itself asks again.
///
/// Each sends what its own iCloud shows, once iCloud has had its chance at
/// launch; what failed is tried again, waiting longer each time. Nothing is
/// sent from the simulator or a launch that sets its own choices (the
/// flows, CI's pictures).
@MainActor
final class ReminderSync {
    static let shared = ReminderSync()

    /// Where the proxy is; nil for a launch that must not reach it.
    private let base: URL?
    private let defaults: UserDefaults
    private let ledger: Ledger
    /// This phone's token while the proxy may still hold it against the viewer's wish.
    private static let forgettingKey = "reminders.forgetting"
    private var started = false
    private var generation = 0
    private var sending = false
    private var again = false
    /// How long a failure waits before the next try: doubled each time, to an hour.
    private var retry: TimeInterval = 0

    init(defaults: UserDefaults = .standard) {
        if !Analytics.isSimulator, SettingsSync.usesCloud(), case .remote(let url) = ScoreboardSource.resolve() {
            base = url
        } else {
            base = nil
        }
        self.defaults = defaults
        ledger = Ledger(defaults: defaults)
    }

    /// Whether this launch tells the proxy anything.
    var reachesProxy: Bool { base != nil }

    /// At launch: what changed while the app was away, then every change
    /// that touches it, and once an hour what another device may have sent
    /// over this one's view.
    func start() {
        guard !started, base != nil else { return }
        started = true
        watch()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in ReminderSync.shared.sendSoon() }
        }
        Task {
            while true {
                try? await Task.sleep(for: .seconds(Ledger.fresh))
                ReminderSync.shared.sendSoon()
            }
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

    /// Once the changes settle, and iCloud has been heard from: a view older
    /// than another device's would send over it. A request already on its
    /// way is never cut short.
    func sendSoon(after delay: TimeInterval = 2) {
        guard base != nil else { return }
        generation += 1
        let mine = generation
        Task {
            try? await Task.sleep(for: .seconds(delay))
            while !SettingsSync.shared.settled { try? await Task.sleep(for: .seconds(1)) }
            guard mine == generation else { return }
            await sendAll()
        }
    }

    private func sendAll() async {
        guard !sending else { again = true; return }
        sending = true
        var failed = false
        repeat {
            again = false
            failed = await sendOnce()
        } while again
        sending = false
        retry = failed ? min(max(retry * 2, 30), 3600) : 0
        if failed { sendSoon(after: retry) }
    }

    /// This phone's own, then every other phone's; whether any of it failed.
    private func sendOnce() async -> Bool {
        let reminders = Reminders.shared
        var failed = false
        #if os(iOS)
        let (mine, done) = await sendMine()
        failed = !done
        #else
        let mine: String? = nil
        #endif
        for phone in reminders.phones.values where phone.token != mine {
            let body = reminders.subscription(token: phone.token, countries: phone.countries, names: phone.names)
            switch await send(body, method: "PATCH") {
            case 200?: break
            case 404?, 410?: reminders.letGo(phoneWith: phone.token)
            default: failed = true
            }
        }
        return failed
    }

    #if os(iOS)
    /// This phone's own reminders, or that it wants none: its token, and
    /// whether the proxy has it.
    private func sendMine() async -> (String?, Bool) {
        guard let token = PushRegistration.shared.token,
              let entry = PushRegistration.entry else { return (nil, true) }
        let reminders = Reminders.shared
        guard reminders.enabled, PushRegistration.shared.allowed else {
            let held = reminders.listen(nil, as: entry, token: token)
            return (token, await forget(token, held: held))
        }
        let phone = Reminders.Phone(token: token, countries: ChannelChoice.shared.countries, names: CompetitionName.translated, at: .now)
        let body = reminders.subscription(token: token, countries: phone.countries, names: phone.names)
        // Its entry gone from iCloud (another device heard Apple called it
        // gone): told again, whatever went before.
        guard await send(body, method: "PUT", always: !reminders.hasPhone(entry)) == 200 else { return (token, false) }
        defaults.removeObject(forKey: Self.forgettingKey)
        reminders.listen(phone, as: entry, token: token)
        return (token, true)
    }

    /// Reminders off here: the proxy is asked to forget this phone, if it
    /// may hold it (`held`: iCloud had its entry, an earlier install's
    /// maybe), until it has answered.
    private func forget(_ token: String, held: Bool) async -> Bool {
        guard let base, held || ledger.holds(token) || defaults.string(forKey: Self.forgettingKey) == token else { return true }
        defaults.set(token, forKey: Self.forgettingKey)
        ledger.forgot(token)
        var request = ScoreboardStore.request(base.appending(path: "v1/reminders"))
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["token": token])
        guard await Self.status(of: request) == 200 else { return false }
        defaults.removeObject(forKey: Self.forgettingKey)
        return true
    }
    #endif

    /// A phone's reminders to the proxy, unless the same went within the
    /// hour (then 200, as if sent): the proxy's answer, nil when none came.
    private func send(_ body: Reminders.Subscription, method: String, always: Bool = false) async -> Int? {
        guard let base else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(body) else { return nil }
        if !always, ledger.isFresh(data, for: body.token, now: .now) { return 200 }
        var request = ScoreboardStore.request(base.appending(path: "v1/reminders"))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let status = await Self.status(of: request)
        ledger.answered(status, to: data, for: body.token, now: .now)
        return status
    }

    private static func status(of request: URLRequest) async -> Int? {
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}

#if os(iOS)
import Foundation
import Observation
import UIKit
import UserNotifications

/// The iPhone's and iPad's side of the kickoff reminders (`Reminders`):
/// asking leave to notify, getting the device's push token from Apple, and
/// telling the proxy what this device wants (`PUT /v1/reminders`) — at
/// launch, at each change, and at least once a day while the app is used —
/// or, once reminders are off here or not allowed, that it wants nothing
/// (`DELETE`).
///
/// Leave is asked when it means something: the first time a team is
/// starred, when My Teams opens with teams in it, when a bell is rung on,
/// or when Settings' switch is turned on; never at a bare launch.
///
/// Nothing is asked, registered or sent from the simulator or a launch that
/// sets its own choices (the flows, CI's pictures).
@MainActor
@Observable
final class PushRegistration {
    static let shared = PushRegistration()

    /// What the viewer allowed in the system's settings.
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let sentKey = "reminders.sent"
    private static let sentAtKey = "reminders.sentAt"
    /// The same subscription is sent again after this long, so the proxy
    /// knows the device is still there.
    private static let refresh: TimeInterval = 86400

    /// Where the proxy is; nil for a launch that must not reach it.
    private let base: URL?

    init() {
        if !Analytics.isSimulator, SettingsSync.usesCloud(), case .remote(let url) = ScoreboardSource.resolve() {
            base = url
        } else {
            base = nil
        }
    }

    var allowed: Bool { [.authorized, .provisional, .ephemeral].contains(authorization) }

    /// At launch: what the system allows, the token if it does, and from
    /// then on a new subscription at every change that touches it.
    func start() {
        guard !started else { return }
        started = true
        watch()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Task { await PushRegistration.shared.refreshAuthorization() } }
        }
        Task { await refreshAuthorization() }
    }

    /// A moment that calls for reminders: leave is asked once, if not given yet.
    func ask() {
        guard base != nil, Reminders.shared.enabled, authorization == .notDetermined else { return }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await refreshAuthorization()
        }
    }

    /// The viewer may have changed it in the system's settings while away.
    /// The token is asked for whatever the answer: Apple gives one without
    /// leave to notify, and it is what tells the proxy to forget the device.
    func refreshAuthorization() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if status != authorization { authorization = status }
        guard base != nil else { return }
        if token == nil { UIApplication.shared.registerForRemoteNotifications() } else { sendSoon() }
    }

    func tokenArrived(_ data: Data) {
        token = data.map { String(format: "%02x", $0) }.joined()
        sendSoon()
    }

    /// Whatever touches what the proxy holds sends again, once the changes settle.
    private func watch() {
        withObservationTracking {
            _ = Favourites.shared.followed
            _ = ChannelChoice.shared.countries
            _ = Reminders.shared.choices
            _ = Reminders.shared.enabled
        } onChange: {
            Task { @MainActor in
                PushRegistration.shared.sendSoon()
                PushRegistration.shared.watch()
            }
        }
    }

    private func sendSoon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await send()
        }
    }

    /// This device's reminders to the proxy: what it wants, or that it wants none.
    private func send() async {
        guard let base, let token else { return }
        let wanted = Reminders.shared.enabled && allowed
        Reminders.shared.announce(wanted)
        var request = ScoreboardStore.request(base.appending(path: "v1/reminders"))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let last = defaults.data(forKey: Self.sentKey)
        if wanted {
            let body = Reminders.shared.subscription(token: token, countries: ChannelChoice.shared.countries)
            guard let data = try? JSONEncoder().encode(body) else { return }
            let sentAt = defaults.object(forKey: Self.sentAtKey) as? Date ?? .distantPast
            if data == last, Date.now.timeIntervalSince(sentAt) < Self.refresh { return }
            request.httpMethod = "PUT"
            request.httpBody = data
        } else {
            guard last != nil else { return }
            request.httpMethod = "DELETE"
            request.httpBody = try? JSONEncoder().encode(["token": token])
        }
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        defaults.set(wanted ? request.httpBody : nil, forKey: Self.sentKey)
        defaults.set(Date.now, forKey: Self.sentAtKey)
    }
}

/// The app's delegate on an iPhone or an iPad, for what SwiftUI does not
/// hand over: the push token, and the reminders themselves — shown even
/// with the app open, and a tap on one opens its game.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        PushRegistration.shared.start()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushRegistration.shared.tokenArrived(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["event"] as? String
        await MainActor.run { Reminders.shared.opening = id }
    }
}
#endif

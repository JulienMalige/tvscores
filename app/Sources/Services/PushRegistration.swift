#if os(iOS)
import Foundation
import Observation
import UIKit
import UserNotifications

/// The iPhone's and iPad's side of the kickoff reminders (`Reminders`):
/// asking leave to notify, and getting the device's push token from Apple.
/// What the proxy is told is `ReminderSync`'s.
///
/// Leave is asked when it means something: the first time a team is
/// starred, when My Teams opens with teams in it, at each tap on a bell
/// before it is given (`Reminders.Leave`: no bell is lit until then,
/// unless another phone of the viewer's takes reminders, and once iOS may
/// ask no more a tap shows the way to its settings), or when Settings'
/// switch is turned on; never at a bare launch.
///
/// Nothing is asked or registered from the simulator or a launch that
/// sets its own choices (the flows, CI's pictures).
@MainActor
@Observable
final class PushRegistration {
    static let shared = PushRegistration()

    /// What the viewer allowed in the system's settings.
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// This device's push token, once Apple has given it.
    private(set) var token: String?
    @ObservationIgnored private var started = false
    /// The game whose bell was tapped while notifications were refused:
    /// rung once the viewer, sent to Settings, allows them and comes back.
    @ObservationIgnored var awaitingLeave: Event?

    /// This device's name for its entry in the viewer's iCloud
    /// (`Reminders.listen`): its own id for the app, which a backup does not
    /// carry to another phone.
    static var entry: String? { UIDevice.current.identifierForVendor?.uuidString }

    var allowed: Bool { [.authorized, .provisional, .ephemeral].contains(authorization) }

    /// At launch: what the system allows, and the token.
    func start() {
        guard !started else { return }
        started = true
        ReminderSync.shared.start()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await PushRegistration.shared.refreshAuthorization() }
        }
        Task { await refreshAuthorization() }
    }

    /// What the bells show and do.
    var leave: Reminders.Leave {
        if allowed || Reminders.asIfListening { return .given }
        return authorization == .notDetermined ? .unasked : .refused
    }

    /// Whether another phone of the viewer's takes reminders.
    var elsewhere: Bool { Reminders.shared.othersListen(besides: Self.entry, token: token) }

    /// A moment that calls for reminders: leave is asked once, if not given yet.
    func ask() {
        Task { _ = await request() }
    }

    /// Leave asked, if iOS may still ask: whether it is given.
    func request() async -> Bool {
        guard ReminderSync.shared.reachesProxy, Reminders.shared.enabled, authorization == .notDetermined else { return allowed }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refreshAuthorization()
        return allowed
    }

    /// A game's bell or its page's pill tapped, lit or not as the viewer
    /// saw it (`Reminders.tap`): whether the way to iOS's settings is to be
    /// shown. What iOS allows is read again first: on an iPad, Settings
    /// open beside the app may have changed it without the app hearing.
    func tapped(_ event: Event, lit: Bool) async -> Bool {
        await refreshAuthorization()
        let reminders = Reminders.shared
        switch Reminders.tap(leave, elsewhere: elsewhere) {
        case .turn:
            // To what the viewer asked for, even if what they saw was out of date.
            if reminders.isReminding(event) == lit { reminders.ring(event) }
            if !lit { ask() }
        case .ask:
            if await request(), !reminders.isReminding(event) { reminders.ring(event) }
        case .explain:
            awaitingLeave = event
            return true
        }
        return false
    }

    /// iOS's settings for the app's notifications.
    static func openSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }

    /// Sent to Settings for a game's bell: what iOS allows is read again
    /// every few seconds for five minutes, or until the game is set, since
    /// Settings open beside the app on an iPad may never make it active
    /// again (code review, 2026-12-14).
    func watchForLeave() {
        Task {
            for _ in 0..<150 {
                try? await Task.sleep(for: .seconds(2))
                guard awaitingLeave != nil else { return }
                await refreshAuthorization()
            }
        }
    }

    /// The viewer may have changed it in the system's settings while away.
    /// The token is asked for whatever the answer: Apple gives one without
    /// leave to notify, and it is what tells the proxy to forget the device.
    func refreshAuthorization() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if status != authorization { authorization = status }
        if allowed, let event = awaitingLeave {
            awaitingLeave = nil
            let reminders = Reminders.shared
            if Reminders.isAhead(event), !reminders.isReminding(event) { reminders.ring(event) }
        }
        if token == nil, ReminderSync.shared.reachesProxy { UIApplication.shared.registerForRemoteNotifications() }
    }

    func tokenArrived(_ data: Data) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        if hex != token { token = hex }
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
        await MainActor.run { Reminders.shared.open(id) }
    }
}
#endif

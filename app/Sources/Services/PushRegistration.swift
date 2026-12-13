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
/// starred, when My Teams opens with teams in it, when a bell is rung on,
/// or when Settings' switch is turned on; never at a bare launch.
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

    /// A moment that calls for reminders: leave is asked once, if not given yet.
    func ask() {
        guard ReminderSync.shared.reachesProxy, Reminders.shared.enabled, authorization == .notDetermined else { return }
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

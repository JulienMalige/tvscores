import SwiftUI

@main
struct TVScoresApp: App {
    init() {
        // The default cache is far too small to hold a board's worth of crests,
        // so images would be refetched every time a row scrolled back into view.
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        LeagueChoice.resetIfAsked()
        // The choices other devices made, before any store reads its own.
        if SettingsSync.usesCloud() { SettingsSync.shared.start() }
        UsageChoice.resetIfAsked()
        Favourites.prepareIfAsked()
        Reminders.resetIfAsked()
        #if os(tvOS)
        // A bell rung or a team starred here reaches the phones' reminders.
        ReminderSync.shared.start()
        #endif
        // A viewer who said yes to sharing is counted from launch (docs/analytics.md).
        Analytics.shared.launch()
    }

    #if os(iOS)
    /// The push token and the reminders themselves (`PushRegistration`).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    /// Read here so a new choice in Settings rebuilds the screens in it at once.
    @AppStorage("appLanguage") private var language: String?
    /// Kept here so rebuilding the screens in a new language keeps the board.
    @State private var store = ScoreboardStore()

    var body: some Scene {
        WindowGroup {
            Group {
                // The remote's menu on a television, the system's split view
                // on an iPhone or an iPad.
                #if os(tvOS)
                Sidebar(store: store)
                #else
                SplitMenu(store: store)
                #endif
            }
            .environment(\.locale, LanguageChoice.locale)
            .id(language ?? "system")
            // A reminder names a few competitions in the phone's language.
            .onChange(of: language) { _, _ in ReminderSync.shared.sendSoon() }
        }
    }
}

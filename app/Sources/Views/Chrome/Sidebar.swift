#if os(tvOS)
import SwiftUI
import UIKit

/// The app's navigation: a menu of ours on the left, and the page it picks.
///
/// Ours rather than tvOS's sidebar (`TabView` with `.sidebarAdaptable`),
/// decided by Julien on 2026-09-28: tvOS's loses focus past seven tabs, so
/// with Home and fifteen competitions the menu opened and shut in one
/// movement from its lower rows — in the television's trace (build 24), and
/// still Apple's known issue on tvOS 26.6 (forum thread 769884). This one is
/// drawn after it: a chip at the top left saying where you are; a press
/// left that finds nothing further left on the page, or Back, opens a panel over the dimmed page with the
/// focus on the current row; right closes it, a click opens the row, and Back
/// in it leaves the app, as from tvOS's own.
///
/// It exists at all because the day buckets only carry competitions that
/// have fixtures: Formula 1 races every other weekend, so its page — and
/// its championship table — were unreachable for eleven days at a time.
struct Sidebar: View {
    /// Owned by the app, not by this view: a new language rebuilds the screens
    /// and must not take the board and its pictures with them.
    let store: ScoreboardStore

    init(store: ScoreboardStore) {
        self.store = store
    }
    /// `-TVScoresMyTeams` starts on My Teams (CI screenshots).
    @State private var selection = LaunchRequest.argument("-TVScoresMyTeams") != nil ? MenuItem.myTeams : .home
    /// Home's and My Teams' day, on their strip.
    @State private var day: Day = LaunchRequest.initialDay().onStrip
    /// The day a competition's page was opened on from the front page, so
    /// Yesterday's La Liga header opens Yesterday's La Liga; a later day of
    /// the strip opens its Upcoming, the whole week.
    @State private var leagueDays: [String: Day] = [:]
    /// The game or race whose page is up, over whatever page it was opened from.
    @State private var game: Event?
    @State private var settingsOpen = false
    /// The picker of teams, over the page.
    @State private var choosingTeams = false
    @State private var homeOpenedRace = false
    @State private var expanded = false
    /// Set while the menu opens or shuts, when focus moves under our feet.
    @State private var moving = false
    /// The page under the chip is scrolled down: the chip shows its icon only.
    @State private var chipShrunk = false
    @FocusState private var menuFocus: MenuItem?

    var body: some View {
        Group {
            if store.ready { root } else { LaunchLoader(progress: store.launchProgress, error: store.error) }
        }
        .task { Diagnostics.shared.start(); store.startAutoRefresh() }
        .onDisappear { store.stopAutoRefresh() }
        .usageQuestion(store: store, covered: game != nil || settingsOpen || choosingTeams)
        // The pictures the system emptied while the app was in the background come back.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await store.rewarm() }
        }
        .onChange(of: selection) { old, new in
            Diagnostics.shared.note("menu \(old) -> \(new)")
            chipShrunk = false
        }
        .onChange(of: expanded) { _, open in
            Diagnostics.shared.note("menu \(open ? "opened" : "shut")")
            Analytics.shared.track(open ? .menuOpened : .menuClosed)
        }
        .onChange(of: store.iconsVersion) { _, v in Diagnostics.shared.note("icons version \(v)") }
        .onChange(of: store.leagues.count) { _, n in
            Diagnostics.shared.note("menu rebuilt: \(n) competitions")
            openRequestedLeague()
            openRequestedGame()
            // A competition gone from the list leaves nothing to show and
            // nothing for the remote to stand on: back to Home.
            if case .league(let key) = selection, !store.leagues.contains(where: { MenuItem.key($0) == key }) {
                selection = .home
            }
        }
    }

    private var root: some View {
        ZStack(alignment: .topLeading) {
            page
                .environment(\.openMenu, openMenu)
                .environment(\.openGame) { event in
                    game = event
                    Analytics.shared.gameOpened(event, board: store.board, from: selection == .home ? "home" : selection == .myTeams ? "my teams" : "competition")
                }
                .environment(\.menuIsOpen) { expanded }
                .environment(\.boardNow, store.board?.generatedAt)
                .environment(\.watchApps, store.board?.apps)
                .environment(\.pageScrolled) { scrolled in
                    if scrolled != chipShrunk { chipShrunk = scrolled }
                }
                // Under a game or Settings the page is out of sight.
                .environment(\.usageCovered, game != nil || settingsOpen || choosingTeams)
            if expanded {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            MenuPanel(sections: sections, selection: selection, expanded: expanded,
                      focus: $menuFocus, pick: pick, shrunk: chipShrunk)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: expanded)
        .fullScreenCover(item: $game) { event in
            // One detail level for every event, a race as a game (Julien,
            // build 30): the card over the page, Back to put it away.
            if event.kind == .race {
                RaceScreen(eventId: event.id, fallback: event, store: store)
            } else {
                GameScreen(eventId: event.id, fallback: event, store: store)
            }
        }
        .fullScreenCover(isPresented: $settingsOpen) { SettingsScreen(leagues: store.leagues, apps: store.board?.apps ?? [:]) }
        .fullScreenCover(isPresented: $choosingTeams) { ChooseTeamsScreen(store: store, leagues: store.leagues) }
        // A competition hidden in Settings while its page was up: back to
        // Home, as for one gone from the list (review, build 36).
        .onChange(of: LeagueChoice.shared.hidden) { _, hidden in
            if case .league(let key) = selection, hidden.contains(key) { selection = .home }
        }
        .onChange(of: menuFocus) { _, focused in
            // Focus gone from every row — a press right onto the page.
            if focused == nil, expanded, !moving { shut() }
        }
        .task {
            // A press left with nothing further left on the page is what
            // opens the menu: the focus engine reports a move that went
            // nowhere, and which way it was headed. An invisible strip along
            // the edge for focus to land on was tried first; the focus
            // engine would not take it (CI, 2026-09-28).
            // The same notice shuts it: a press right from a row with
            // nothing beside it on the page (Home, at the top) goes nowhere,
            // and tvOS's own sidebar shuts on any press right.
            for await note in NotificationCenter.default.notifications(named: UIFocusSystem.movementDidFailNotification) {
                // A game's page over everything owns the remote: a press left
                // on it is not the page underneath asking for the menu (build 28).
                guard let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext,
                      !moving, game == nil, !settingsOpen, !choosingTeams, !UsageQuestion.isUp else { continue }
                if context.focusHeading.contains(.left), !expanded { openMenu() }
                if context.focusHeading.contains(.right), expanded { shut() }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            if LaunchRequest.argument("-TVScoresMenuOpen") != nil { openMenu() }
            // `-TVScoresSettings` opens the settings card (CI screenshots).
            if LaunchRequest.argument("-TVScoresSettings") != nil { settingsOpen = true }
            // `-TVScoresMyTeams choose` opens the picker over it (CI screenshots).
            if LaunchRequest.argument("-TVScoresMyTeams") == "choose" { choosingTeams = true }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch selection {
        case .home:
            HomeScreen(store: store, day: $day, openLeague: open, openMyTeams: { selection = .myTeams }, openedInitialRace: $homeOpenedRace)
        case .myTeams:
            MyTeamsScreen(store: store, day: $day, chooseTeams: { choosingTeams = true })
        case .league(let key):
            if let league = store.leagues.first(where: { MenuItem.key($0) == key }) {
                CompetitionScreen(ref: LeagueRef(league), store: store, day: leagueDays[key] ?? LaunchRequest.initialDay().onSwitch)
                // Made afresh for a day picked on the front page.
                .id("\(key)|\(leagueDays[key].map { "\($0)" } ?? "")")
            }
        case .settings:
            EmptyView() // never a page: picking it opens the card
        }
    }

    private var sections: [(section: SportSection, leagues: [LeagueSummary])] {
        SportSection.grouped(store.leagues)
    }

    // MARK: Opening and shutting

    private func openMenu() {
        guard !expanded else { return }
        moving = true
        expanded = true
        Task { @MainActor in
            // The rows exist from the next frame; focus can be put there then.
            try? await Task.sleep(for: .milliseconds(60))
            menuFocus = selection
            try? await Task.sleep(for: .milliseconds(300))
            moving = false
        }
    }

    private func shut() {
        moving = true
        expanded = false
        menuFocus = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            moving = false
        }
    }

    private func pick(_ item: MenuItem) {
        if item == .settings {
            shut()
            settingsOpen = true
            return
        }
        // A new page only: picking the one shown just shuts the menu.
        if case .league(let key) = item, item != selection {
            Analytics.shared.competitionOpened(key, day: leagueDays[key] ?? LaunchRequest.initialDay().onSwitch, from: "menu")
        }
        selection = item
        shut()
    }

    /// A competition opened from the front page: its own row, on the day the
    /// front page was showing.
    private func open(_ ref: LeagueRef) {
        let key = MenuItem.key(ref)
        guard store.leagues.contains(where: { MenuItem.key($0) == key }), LeagueChoice.shared.isShown(key) else { return }
        // A day of the strip is in a competition's Upcoming.
        leagueDays[key] = day.onSwitch
        selection = .league(key)
        Analytics.shared.competitionOpened(key, day: day.onSwitch, from: "home")
    }

    /// `-TVScoresLeague f1` opens that competition (CI screenshots).
    private func openRequestedLeague() {
        guard let hit = LaunchRequest.league(in: store.leagues) else { return }
        selection = .league(MenuItem.key(hit))
    }

    /// `-TVScoresGame final` opens the first game in that state (CI
    /// screenshots); `LaunchRequest` reads the rest of what it can say.
    private func openRequestedGame() {
        guard let wanted = LaunchRequest.argument("-TVScoresGame"), let board = store.board else { return }
        game = LaunchRequest.game(wanted, in: board)
    }
}
#endif

import SwiftUI

/// One competition under its page's heading: its day, its games, its table.
///
/// The day switch stays between seasons, as in Apple Sports: an empty day
/// says when the new season starts.
struct CompetitionSection: View {
    let ref: LeagueRef
    let store: ScoreboardStore
    @Binding var day: Day

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.sectionGap / 2) {
            BoardCard(day: $day, now: store.board?.generatedAt ?? .now) { games }
            StandingsSection(ref: ref, store: store, carded: true)
        }
        .onChange(of: day) { _, picked in Analytics.shared.track(.dayPicked(picked, on: MenuItem.key(ref))) }
    }

    @ViewBuilder
    private var games: some View {
        let groups = (store.board?.groups(for: day) ?? []).filter { ref.matches($0) }
        if groups.isEmpty {
            // Up to the season's first day: an empty day after it is just empty.
            if let next = ref.next, next.start > .now, onOrBefore(next.start),
               let season = OffseasonSection.season(of: next, league: ref.name) {
                OffseasonSection(next: next, season: season)
            } else {
                EmptyDay(day: day)
            }
        } else {
            ForEach(groups) { group in
                LeagueSection(group: group, day: day, now: store.board?.generatedAt ?? .now, showHeader: false, onPage: true)
            }
        }
    }

    private func onOrBefore(_ start: Date) -> Bool {
        guard let date = store.board?.date(of: day) else { return true }
        return date <= Calendar.current.startOfDay(for: start)
    }
}

import SwiftUI

/// The day switch, centred on top of the board card. Home and My Teams
/// have the strip: yesterday, today and the next seven days, each its
/// weekday over its date, sliding sideways where they do not all fit
/// (Julien, 2026-11-29, from Flashscore's). A competition keeps
/// Yesterday, Today, Upcoming.
struct DayTabs: View {
    @Binding var selected: Day
    var days: [Day] = Day.switchDays
    /// What "today" is: the board's clock, so a bundled board reads right.
    var now: Date = .now
    var onFocusArrived: () -> Void = {}

    var body: some View {
        Segments(selection: $selected, options: days.map { .init(value: $0, title: title($0), spoken: spoken($0)) }, claimsFocus: true, centred: true,
                 scrolls: days != Day.switchDays, onFocusArrived: onFocusArrived)
            .accessibilityIdentifier("day.switch")
    }

    private func title(_ d: Day) -> Text {
        switch d {
        case .yesterday where days != Day.switchDays: dated(Text(date(-1), format: .dateTime.weekday(.abbreviated)), -1)
        case .yesterday: Text("tab.yesterday")
        case .today where days != Day.switchDays: dated(Text("tab.today"), 0)
        case .today: Text("tab.today")
        case .upcoming: Text("tab.upcoming")
        case .ahead(let n): dated(Text(date(n), format: .dateTime.weekday(.abbreviated)), n)
        }
    }

    /// Read aloud: "Yesterday", "Today", "Tomorrow", then the full date.
    private func spoken(_ d: Day) -> Text? {
        switch d {
        case .yesterday: Text("tab.yesterday")
        case .today: Text("tab.today")
        case .upcoming: nil
        case .ahead(1): Text("tab.tomorrow")
        case .ahead(let n): Text(date(n), format: .dateTime.weekday(.wide).day().month(.wide))
        }
    }

    /// The day's name over its date, smaller: "Wed" over "Nov 18".
    private func dated(_ name: Text, _ offset: Int) -> Text {
        name + Text(verbatim: "\n") + Text(date(offset), format: .dateTime.day().month(.abbreviated)).font(.caption)
    }

    private func date(_ offset: Int) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) ?? now
    }
}

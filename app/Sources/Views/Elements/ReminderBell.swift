import SwiftUI

/// The bell beside a game's time (Julien, 2026-12-13; `Reminders`): lit
/// when its reminder goes, a game of My Teams or one rung for; on a phone,
/// hollow on any other game to come, and a tap turns it over. Drawn over
/// the row's middle, after the time, so the time stays centred between
/// the two sides; under the time and the channel on a phone's game row,
/// whose middle is no wider than its time. The television's rows show
/// only the lit bell: the remote rings it on the game's page.
struct ReminderBell: View {
    let event: Event
    /// Under the time: no taller than its glyph, though a finger still finds it.
    var under = false
    private let reminders = Reminders.shared
    /// The board's clock: a bundled board's games are still to come in its own time.
    @Environment(\.boardNow) private var boardNow

    var body: some View {
        if reminders.shows(event, now: boardNow ?? .now) {
            let on = reminders.isReminding(event)
            #if os(iOS)
            Button {
                reminders.ring(event)
                if !on { PushRegistration.shared.ask() }
            } label: {
                glyph(on)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(Self.said(on)))
            .accessibilityIdentifier("bell.\(event.id)")
            #else
            if on {
                glyph(on)
                    .accessibilityLabel(Text(Self.said(on)))
                    .accessibilityIdentifier("bell.\(event.id)")
            }
            #endif
        }
    }

    /// "Reminder set" or "Remind me": what the bell says, here and on the page's pill.
    static func said(_ on: Bool) -> LocalizedStringKey { on ? "reminder.set" : "reminder.add" }

    private func glyph(_ on: Bool) -> some View {
        Image(systemName: on ? "bell.fill" : "bell")
            .font(.system(size: Metrics.bellGlyph, weight: .semibold))
            .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .frame(width: Metrics.bellTap, height: under ? nil : Metrics.bellTap)
            .contentShape(Rectangle().inset(by: under ? -Metrics.bellReach : 0))
    }
}

extension View {
    /// The game's bell after this, the time it follows, outside its layout.
    func reminderBell(_ event: Event) -> some View {
        overlay(alignment: .trailing) {
            ReminderBell(event: event)
                .alignmentGuide(.trailing) { $0[.leading] - Metrics.bellGap }
        }
    }
}

/// A game's or a race's page, under its header: "Remind me", or "Reminder
/// set" with the bell lit, as a pill the remote or a finger turns over.
struct ReminderPill: View {
    let event: Event
    /// The board's clock: a bundled board's games are still to come in its
    /// own time. Handed in, as a page over the television's menu is out of
    /// the reach of the board's environment.
    let now: Date
    private let reminders = Reminders.shared

    var body: some View {
        if reminders.shows(event, now: now) {
            let on = reminders.isReminding(event)
            Button {
                reminders.ring(event)
                #if os(iOS)
                if !on { PushRegistration.shared.ask() }
                #endif
            } label: {
                PillLabel(on: on)
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityIdentifier("reminder.pill")
            .accessibilityValue(Text(UsageChoiceSection.state(on)))
        }
    }
}

private struct PillLabel: View {
    let on: Bool
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        Label(ReminderBell.said(on), systemImage: on ? "bell.fill" : "bell")
            .font(.callout.weight(.semibold))
            .padding(.vertical, Metrics.pillInsetV)
            .padding(.horizontal, Metrics.pillInsetH)
            // Lit like the menu's current row when the reminder is set.
            .focusGlass(isFocused, in: Capsule(), resting: on ? 0.16 : 0.08)
            .scaleEffect(isFocused ? 1.04 : 1)
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

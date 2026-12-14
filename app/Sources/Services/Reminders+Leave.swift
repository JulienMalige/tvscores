import Foundation

/// What a phone's bell shows and does with the leave its viewer gave iOS to
/// notify (Julien, 2026-12-14: "if it refuses, the bell skip, but every
/// time it click on it, it re-asks. Or if it cannot re-ask, it say that's
/// going on the setting, enabling notifications"). A lit bell is a reminder
/// that will come, so none is lit before leave is given; a tap then asks
/// for it, and once iOS may ask no more, shows the way to its settings.
extension Reminders {
    enum Leave {
        /// Notifications allowed, or, for CI's pictures, as if they were.
        case given
        /// Never asked: iOS may still ask.
        case unasked
        /// Refused, in iOS's prompt or its settings: iOS asks no more.
        case refused
    }

    /// What a tap on a game's bell, or on its page's pill, does.
    enum Tap: Equatable {
        /// Turns the game's reminder over.
        case turn
        /// Asks iOS for leave, and rings the game on once it is given.
        case ask
        /// Shows the way to iOS's settings.
        case explain
    }

    static func lit(reminding: Bool, leave: Leave) -> Bool { reminding && leave == .given }

    static func tap(_ leave: Leave) -> Tap {
        switch leave {
        case .given: .turn
        case .unasked: .ask
        case .refused: .explain
        }
    }
}

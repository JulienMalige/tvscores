import Foundation

/// What `Reminders` keeps, on the device and in the viewer's iCloud.
extension Reminders {
    /// A bell rung against what My Teams would do: on for a game of no
    /// followed side, off for one of a followed side.
    struct Choice: Equatable {
        let on: Bool
        /// When the game starts, to let the choice go after it.
        let start: Date

        init(on: Bool, start: Date) {
            self.on = on
            self.start = start
        }

        init?(_ plist: Any?) {
            guard let dict = plist as? [String: Any], let on = dict["on"] as? Bool, let start = dict["start"] as? Double else { return nil }
            self.init(on: on, start: Date(timeIntervalSince1970: start))
        }

        var plist: [String: Any] { ["on": on, "start": start.timeIntervalSince1970] }
    }

    /// What a phone that takes reminders keeps in the viewer's iCloud: what
    /// any of their devices needs to send that phone's reminders anew.
    struct Phone: Equatable {
        let token: String
        /// The countries whose channel its reminders name.
        let countries: [String]
        /// The competitions its language names otherwise (`CompetitionName`).
        let names: [String: String]
        /// When it last said so.
        let at: Date

        init(token: String, countries: [String], names: [String: String], at: Date) {
            (self.token, self.countries, self.names, self.at) = (token, countries, names, at)
        }

        init?(_ plist: Any?) {
            guard let dict = plist as? [String: Any], let token = dict["token"] as? String, let at = dict["at"] as? Double else { return nil }
            self.init(token: token, countries: dict["countries"] as? [String] ?? [], names: dict["names"] as? [String: String] ?? [:],
                      at: Date(timeIntervalSince1970: at))
        }

        var plist: [String: Any] { ["token": token, "countries": countries, "names": names, "at": at.timeIntervalSince1970] }
    }
}

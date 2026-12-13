import Foundation

extension ReminderSync {
    /// What this device last told the proxy for each phone, and when. The
    /// same is not sent again within the hour; a phone with a record may be
    /// held by the proxy, so turning reminders off there asks it to forget.
    struct Ledger {
        let defaults: UserDefaults
        private static let key = "reminders.sentTo"
        /// The same body goes again after this long: another device may have sent over it.
        static let fresh: TimeInterval = 3600

        private var all: [String: Any] { defaults.dictionary(forKey: Self.key) ?? [:] }

        func isFresh(_ body: Data, for token: String, now: Date) -> Bool {
            guard let last = all[token] as? [String: Any], last["body"] as? Data == body,
                  let at = last["at"] as? Date else { return false }
            return now.timeIntervalSince(at) < Self.fresh
        }

        func holds(_ token: String) -> Bool { all[token] != nil }

        /// The proxy's answer: 200, it holds this body; 404 or 410, it holds
        /// nothing for that phone; none, it may have taken it; any other, it
        /// holds what it held.
        func answered(_ status: Int?, to body: Data, for token: String, now: Date) {
            var all = self.all
            switch status {
            case 200?: all[token] = ["body": body, "at": now] as [String: Any]
            case 404?, 410?: all[token] = nil
            case nil where all[token] == nil: all[token] = ["body": Data(), "at": Date.distantPast] as [String: Any]
            default: return
            }
            defaults.set(all, forKey: Self.key)
        }

        func forgot(_ token: String) {
            var all = self.all
            all[token] = nil
            defaults.set(all, forKey: Self.key)
        }
    }
}

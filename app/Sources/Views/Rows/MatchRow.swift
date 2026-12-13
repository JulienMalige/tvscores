import SwiftUI

/// Apple Sports row shape: the crest with the name under it, the score
/// beside it, the status in the middle, and the same mirrored for the away
/// side. Stacked rather than side by side (Julien, 2026-09-19, from the
/// Apple Sports app: "the logo and the name on the bottom"): the crest is
/// what the eye reads from the sofa, and the name sits under it in small
/// type as a caption.
struct MatchRow: View {
    let event: Event
    @Environment(\.openGame) private var openGame

    var body: some View {
        Button {
            openGame(event)
        } label: {
            // A result is a line per player with each set's games; a match
            // to come keeps the two sides facing, its time between them,
            // as Apple Sports lists both (Julien, build 32).
            if event.sport == "tennis", event.status.state != .scheduled {
                TennisRowContent(event: event)
            } else {
                MatchRowContent(event: event)
            }
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityIdentifier("match.\(event.id)")
    }
}

private struct MatchRowContent: View {
    let event: Event
    private let favourites = Favourites.shared
    @Environment(\.isFocused) private var isFocused
    @Environment(\.watchApps) private var apps

    var body: some View {
        VStack(spacing: .tv(6)) {
            // Where a tennis match is, in grey over it: "China Open · Round of 32".
            if let caption {
                Text(verbatim: caption)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            line
        }
        .padding(.vertical, Metrics.matchRowPad)
        .rowSurface(focused: isFocused, resting: 0)
    }

    private var caption: String? {
        guard let name = event.competition?.name else { return nil }
        return [name, event.round].compactMap { $0 }.joined(separator: " · ")
    }

    private var line: some View {
        HStack(spacing: 0) {
            side(event.home)
            middle(event.score?.home, record: event.records?.home, winner: winner == .home)
                .frame(width: Metrics.matchScore, alignment: .center)
            VStack(spacing: .tv(4)) {
                StatusLabel(status: event.status, start: event.start, compact: true, sport: event.sport)
                    #if os(tvOS)
                    .reminderBell(event)
                    #endif
                if let channels = event.listing(apps) { ChannelsLabel(channels: channels) }
                #if os(iOS)
                // A phone's middle is no wider than the time: the bell goes under it.
                ReminderBell(event: event, under: true)
                #endif
            }
            .frame(maxWidth: .infinity)
            middle(event.score?.away, record: event.records?.away, winner: winner == .away)
                .frame(width: Metrics.matchScore, alignment: .center)
            side(event.away)
        }
    }

    private enum Winner { case home, away, nobody }

    private var winner: Winner {
        guard event.status.state == .final, let h = event.score?.home, let a = event.score?.away else { return .nobody }
        return h > a ? .home : a > h ? .away : .nobody
    }

    /// The crest, and the name under it as a caption, centred on the crest
    /// — the same column on either side of the row.
    @ViewBuilder
    private func side(_ team: TeamRef?) -> some View {
        VStack(spacing: Metrics.matchNameGap) {
            if let team {
                Group {
                    if team.logo == nil, team.flag != nil || team.photo != nil {
                        PersonMark(photo: team.photo, flag: team.flag, monogram: team.short, size: Metrics.matchMark)
                    } else {
                        TeamMark(code: team.short, logo: team.logo, size: Metrics.matchMark)
                    }
                }
                // A followed side has a star before its crest, as Apple
                // Sports marks the viewer's teams (Julien, 2026-11-15).
                .overlay(alignment: .leading) {
                    if let key = team.followKey(event.sport), favourites.isFollowed(key) {
                        Image(systemName: "star.fill")
                            .font(.system(size: Metrics.matchMark * 0.22, weight: .semibold))
                            .offset(x: -Metrics.matchMark * 0.42)
                            .accessibilityIdentifier("followed.\(key)")
                    }
                }
                Text(event.sport == "tennis" ? TennisRowContent.shortName(team) : team.label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: Metrics.matchSide)
    }

    /// Beside the crest: the score once there is one; before, the side's
    /// record in small grey where the score will go, as Apple Sports.
    @ViewBuilder
    private func middle(_ value: Int?, record: String?, winner: Bool) -> some View {
        if event.status.state == .scheduled {
            // Nothing to come yet: the side's record when its table gives
            // one, else nothing — a dash read as a score of none.
            if let record {
                Text(verbatim: record)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        } else {
            scoreText(value, winner: winner)
        }
    }

    private func scoreText(_ value: Int?, winner: Bool) -> some View {
        Text(value.map { String($0) } ?? "–")
            .font(.system(size: Metrics.matchScoreType, weight: .bold).width(.condensed))
            .monospacedDigit()
            .foregroundStyle(loser(winner) ? .secondary : .primary)
    }

    private func loser(_ isWinner: Bool) -> Bool {
        self.winner != .nobody && !isWinner
    }
}

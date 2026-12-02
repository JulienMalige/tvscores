import SwiftUI

/// A choice between a few things — the day switch, the table switch under a
/// competition — as a row of pills the way the Apple TV app switches
/// seasons: bare words in grey, the one chosen on a light pill, the one the
/// remote is on white with dark words, no bar behind them, chosen on click.
/// The day strip's pills are rounded squares instead (`squared`).
/// Apple's own switch is buttons too, not the segmented control (whose
/// track cannot be removed); Julien asked for its look on 2026-09-20.
///
/// Pills of ours rather than the system control, for one reason found on
/// the television: the system control keeps focus at its first segment on a
/// press left, so the menu could not be opened from it. SwiftUI buttons hand
/// focus on as any row does. Borderless, so no platter of the system's own
/// appears behind the pill.
struct Segments<Value: Hashable>: View {
    struct Option {
        let value: Value
        let title: Text
        /// What VoiceOver and the flows read, where the title is two lines.
        var spoken: Text? = nil
    }

    @Binding var selection: Value
    let options: [Option]
    /// Sends focus arriving for the first time to the chosen pill — for the
    /// day switch at the top of a page, which is where a page should start.
    var claimsFocus = false
    /// In the middle of its row, as the switch on top of a board card.
    var centred = false
    /// A strip that scrolls sideways when its pills are wider than the
    /// card, as the day strip on a phone: the chosen one is brought into
    /// view. Centred when they fit.
    var scrolls = false
    /// Rounded squares with the game rows' corner instead of capsules: the
    /// day strip's, whose two lines made a capsule nearly round (Julien,
    /// 2026-12-01).
    var squared = false
    /// Told when focus first lands on a pill, so the page can open its rows.
    var onFocusArrived: () -> Void = {}
    /// The pill the remote is on, by position.
    @FocusState private var focused: Int?
    @Environment(\.menuIsOpen) private var menuIsOpen
    @State private var claimed = false
    /// The strip's own width, measured.
    @State private var stripWidth: CGFloat = 0

    var body: some View {
        if scrolls {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    // Room inside the clip for a lit pill, which grows; at
                    // least the strip's width, so pills that fit are centred.
                    // The fade's band comes on top of that room, so a day
                    // scrolled to the end is whole.
                    pills.padding(.horizontal, Metrics.pillGap + Metrics.stripFade).padding(.vertical, Metrics.pillGap / 2)
                        .frame(minWidth: stripWidth)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                // Days sliding past fade out at the sides rather than being
                // cut there (Julien, 2026-12-01).
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Metrics.stripFade)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Metrics.stripFade)
                    }
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { stripWidth = $0 }
                .onAppear { if let chosen { reader.scrollTo(chosen, anchor: .center) } }
                .onChange(of: selection) { _, _ in
                    guard let chosen else { return }
                    withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(chosen, anchor: .center) }
                }
            }
        } else {
            HStack {
                if centred { Spacer() }
                pills
                Spacer()
            }
        }
    }

    private var chosen: Int? { options.firstIndex { $0.value == selection } }

    private var pills: some View {
        HStack(spacing: Metrics.pillGap) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Button {
                    selection = option.value
                } label: {
                    Pill(title: option.title, selected: selection == option.value, narrow: scrolls, squared: squared)
                }
                .id(index)
                .accessibilityLabel(option.spoken ?? option.title)
                .buttonStyle(.borderless)
                .focusEffectDisabled()
                .focused($focused, equals: index)
            }
        }
        // Focus arriving on the switch lands on the pill chosen, not the
        // first: a page opened on Today starts on Today (Julien,
        // 2026-09-28: "yesterday is focused when in fact today is active").
        .defaultFocus($focused, options.firstIndex { $0.value == selection })
        // The hint above is not enough for a page made as the menu shuts:
        // the engine puts focus on the first pill on its own, and later
        // than any fixed wait (CI, 2026-09-28). So the day switch watches
        // for focus arriving: the first time it does, on a pill other
        // than the chosen one, it moves to the chosen one. Only that
        // first arrival — a move along the pills after it is the viewer's.
        .onChange(of: focused) { old, new in
            if new != nil { onFocusArrived() }
            guard claimsFocus, !claimed, old == nil, let new else { return }
            claimed = true
            if let chosen = options.firstIndex(where: { $0.value == selection }), chosen != new {
                focused = chosen
            }
        }
        // Centred on its card, the switch is no longer nearest the top
        // left, where tvOS puts first focus: a league heading or the
        // first game took it, and the switch never saw focus arrive
        // (CI, 2026-09-28). So the day switch takes focus once, just
        // after its page appears — before a person has pressed anything.
        // A prefersDefaultFocus hint and a resetFocus on the page's scope
        // were tried first; neither moved it.
        .task {
            guard claimsFocus else { return }
            try? await Task.sleep(for: .milliseconds(450))
            // A press left in that time opened the menu: focus is the
            // viewer's there, and taking it back would shut the menu.
            guard !claimed, !menuIsOpen(), let chosen = options.firstIndex(where: { $0.value == selection }) else { return }
            claimed = true
            focused = chosen
        }
    }

    private struct Pill: View {
        let title: Text
        let selected: Bool
        var narrow = false
        var squared = false
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            let label = title
                .font(.body.weight(.medium))
                .multilineTextAlignment(.center)
                .padding(.vertical, Metrics.pillInsetV)
                .padding(.horizontal, narrow ? Metrics.stripPillInsetH : Metrics.pillInsetH)
            Group {
                if squared, #available(tvOS 26, iOS 26, *) {
                    // The day strip on Liquid Glass (Julien, 2026-12-01), its
                    // words white. The bright glass is the Apple TV's day the
                    // remote is on; a touch screen has no focus, so its chosen
                    // day takes the bright glass. On a television the chosen
                    // day the remote has left keeps clear glass, which reads
                    // darker on the card, to tell the two apart.
                    label
                        .foregroundStyle(isFocused || selected ? Color.white : Color.secondary)
                        .glassEffect(lit ? .regular.tint(.white.opacity(Metrics.glassFill)).interactive()
                                     : selected ? .regular : .identity, in: shape)
                } else {
                    label
                        .foregroundStyle(isFocused ? Color.black : selected ? Color.white : Color.secondary)
                        .background(shape.fill(isFocused ? Color.white : Color.white.opacity(selected ? 0.22 : 0)))
                }
            }
            .scaleEffect(isFocused ? 1.06 : 1)
            .animation(.easeOut(duration: 0.15), value: isFocused)
            // A tap moves the glass from one day to the next smoothly.
            .animation(.easeOut(duration: 0.2), value: selected)
        }

        /// On the bright glass: the pill the remote is on, or on a touch
        /// screen the chosen one.
        private var lit: Bool {
            #if os(tvOS)
            isFocused
            #else
            selected
            #endif
        }

        /// Squared, the strip and the rows under it light up alike (over
        /// Apple's capsule for a row of buttons); otherwise the capsule.
        private var shape: AnyShape {
            squared ? AnyShape(RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)) : AnyShape(Capsule())
        }
    }
}

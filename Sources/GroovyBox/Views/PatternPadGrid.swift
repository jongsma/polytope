import AppKit
import SwiftUI

/// Hover text for a pattern pad, kept here so it is tested.
enum PatternPadText {
    /// The pad's tooltip for the "Pattern pad click" preference.
    /// In SONG a click only selects, whatever the preference: the song
    /// picks what plays.
    static func tooltip(number: Int, click: PatternPadClick, songMode: Bool = false) -> String {
        if songMode { return "Pattern \(number): click to select (the song picks what plays)" }
        switch click {
        case .selectAndQueue:
            return "Pattern \(number): click to select and queue, Option-click to select only"
        case .selectOnly:
            return "Pattern \(number): click to select, Option-click to select and queue"
        }
    }
}

/// The 16 pattern pads in the control bar, an 8 x 2 block beside the
/// display (1-8 on top, 9-16 below; multiple patterns, spec "UI"; control
/// bar design). Playing is filled `theme.bass` (the transport green),
/// queued is filled `theme.queued` and blinks until it starts (steady
/// under Reduce Motion), the selected pattern (the one the grid shows)
/// carries an outline ring, a pad with any step on shows a dot and an
/// empty one is dimmed. A click goes through `SequencerEngine.padClick`
/// with Option read at the click; the context menu copies, pastes and
/// clears the whole pattern. A view of its own so the 30 Hz poll's
/// `playingPattern` redraws only the pads, not the toolbar. No PATTERN
/// label: the block's place and its container label say what it is.
struct PatternPadGrid: View {
    static let columns = 8
    /// The block's size: two rows of pads plus the selected ring's outset
    /// on every side, so the ring is inside the block's frame (and the
    /// toolbar item's), never clipped by the 44 pt bar row.
    static var size: CGSize {
        let rows = CGFloat(Const.patternCount / columns)
        return CGSize(
            width: CGFloat(columns) * PatternPad.width + CGFloat(columns - 1) * PatternPad.spacing
                + 2 * PatternPad.ringOutset,
            height: rows * PatternPad.height + (rows - 1) * PatternPad.spacing
                + 2 * PatternPad.ringOutset)
    }
    let engine: SequencerEngine
    @Environment(\.preferences) private var preferences

    /// Pad indices per row: 0-7, then 8-15.
    static func rows() -> [[Int]] {
        stride(from: 0, to: Const.patternCount, by: columns).map {
            Array($0..<min($0 + columns, Const.patternCount))
        }
    }

    var body: some View {
        let pv = engine.patternView
        let content = (0..<Const.patternCount).map { pv.hasContent(pattern: $0) }
        let pads = PatternPadModel.pads(playing: engine.playingPattern,
                                        queued: pv.queuedPattern,
                                        selected: pv.selectedPattern,
                                        content: content)
        let picking = engine.modAssign.isPickingHits
        VStack(spacing: PatternPad.spacing) {
            ForEach(Self.rows(), id: \.self) { row in
                HStack(spacing: PatternPad.spacing) {
                    ForEach(row, id: \.self) { index in
                        let pad = pads[index]
                        // In SONG a click only selects (padClick), so the
                        // pad reads as stopped: no queue hint, no second action.
                        PatternPad(model: pad,
                                   tooltip: PatternPadText.tooltip(number: pad.number,
                                                                   click: preferences.patternPadClick,
                                                                   songMode: pv.songMode),
                                   isPlayingTransport: engine.isPlaying && !pv.songMode,
                                   click: preferences.patternPadClick,
                                   onClick: { option in engine.padClick(pad.index, option: option) })
                            .contextMenu {
                                Button(PatternCommandTitles.copyPattern) {
                                    engine.copyPattern(pad.index)
                                }
                                Button(PatternCommandTitles.pastePattern) {
                                    engine.pastePattern(into: pad.index)
                                }
                                .disabled(picking || !engine.canPastePattern)
                                Button(PatternCommandTitles.clearPattern) {
                                    engine.clearWholePattern(pad.index)
                                }
                                .disabled(picking)
                            }
                    }
                }
            }
        }
        // Room for the selected ring around the outer pads.
        .padding(PatternPad.ringOutset)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Patterns")
        .notMappable()
    }
}

/// One pattern pad (`PatternPadModel`).
struct PatternPad: View {
    static let width: CGFloat = 26
    static let height: CGFloat = 19
    /// The gap between pads; the selected ring (`ringOutset` outside the
    /// pad) fits inside it.
    static let spacing: CGFloat = 3
    /// How far the selected ring reaches outside the pad. The grid pads
    /// itself by this much, so two rows, the gap and the ring make 44 pt.
    static let ringOutset: CGFloat = 1.5
    static let cornerRadius: CGFloat = 5
    /// Half period of the queued blink.
    static let blinkInterval: TimeInterval = 0.4

    let model: PatternPadModel
    let tooltip: String
    let isPlayingTransport: Bool
    let click: PatternPadClick
    /// Called with whether Option was held at the click.
    let onClick: (Bool) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            onClick(NSEvent.modifierFlags.contains(.option))
        } label: {
            if model.isQueued && !reduceMotion {
                TimelineView(.periodic(from: .now, by: Self.blinkInterval)) { context in
                    let phase = Int(context.date.timeIntervalSinceReferenceDate / Self.blinkInterval)
                    face(lit: phase % 2 == 0)
                }
            } else {
                face(lit: true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityHint(isPlayingTransport ? hint : "Selects the pattern")
        // While stopped both clicks only select: no second action.
        .accessibilityActions {
            if isPlayingTransport {
                Button(secondaryActionName) { onClick(true) }
            }
        }
        .tooltip(tooltip)
    }

    /// The fill: playing green, queued orange / peach (empty in the blink's off
    /// phase), else the empty-cell neutral.
    private func fill(lit: Bool) -> Color {
        if model.isPlaying { return theme.bass }
        if model.isQueued { return lit ? theme.queued : Color.primary.opacity(0.08) }
        return Color.primary.opacity(0.08)
    }

    /// True when the face is a filled pastel (black foreground).
    private func filled(lit: Bool) -> Bool {
        model.isPlaying || (model.isQueued && lit)
    }

    private func face(lit: Bool) -> some View {
        let onFill = filled(lit: lit)
        let foreground: Color = onFill ? .black
            : (model.hasContent ? Color.primary : Color.secondary.opacity(0.6))
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius)
        return ZStack(alignment: .topTrailing) {
            shape.fill(fill(lit: lit))
            // The blink's off phase keeps a queued-colour outline, so the pad
            // never loses its queued colour.
            if model.isQueued && !model.isPlaying && !lit {
                shape.strokeBorder(theme.queued, lineWidth: 1.5)
            }
            Text("\(model.number)")
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.hasContent {
                Circle()
                    .fill(onFill ? Color.black.opacity(0.7) : Color.primary.opacity(0.7))
                    .frame(width: 4, height: 4)
                    .padding(2)
            }
        }
        .frame(width: Self.width, height: Self.height)
        // Queued pads stay at full strength through the blink.
        .opacity(model.hasContent || model.isPlaying || model.isQueued || model.isSelected ? 1 : 0.6)
        // Selected: a ring just outside the pad, so it reads on any fill;
        // 1.5 pt wide, so it fits the 3 pt gap.
        .overlay {
            if model.isSelected {
                RoundedRectangle(cornerRadius: Self.cornerRadius + Self.ringOutset)
                    .strokeBorder(Color.primary, lineWidth: Self.ringOutset)
                    .padding(-Self.ringOutset)
            }
        }
        .contentShape(shape)
    }

    /// VoiceOver hint while playing: what a plain activate does.
    private var hint: String {
        click == .selectAndQueue ? "Selects and queues the pattern" : "Selects the pattern"
    }

    /// The VoiceOver action for the Option-click.
    private var secondaryActionName: String {
        click == .selectAndQueue ? "Select only" : "Select and queue"
    }
}

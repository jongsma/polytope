import SwiftUI

/// The control bar's display: a rounded, darker two-row panel in the
/// centre of the toolbar (docs/plans/2026-12-07-control-bar-design.md).
/// Row 1: the PATTERN / SONG switch and TAP. Row 2: BPM and the groove
/// (PATTERN), or BPM, the song clock and the groove as an icon (SONG).
/// Fixed width, so switching mode, editing the BPM or the clock ticking
/// never shifts the centred group. The body reads only `songMode`: the
/// clock (`SongClock`) and the meter redraw in their own views.
struct ControlBarDisplay: View {
    /// Fits the widest row plus the horizontal padding: SONG row 2 (BPM,
    /// the clock and the groove icon) with the longest clock a song can
    /// show, four minute digits on both sides ("3251:16 / 3276:52": 128
    /// rows x 64 repeats x 64 steps at 40 BPM; measured 216 pt with the
    /// clock in caption), with 4 pt to spare;
    /// `ControlBarLayoutTests.displayRowsFit` checks it.
    static let width: CGFloat = 232
    /// Each row's height; two rows and the padding fit the 44 pt bar row.
    static let rowHeight: CGFloat = 18
    static let horizontalPadding: CGFloat = 6
    static let verticalPadding: CGFloat = 3
    static let cornerRadius: CGFloat = 6

    let patternView: PatternView
    let engine: SequencerEngine
    /// T, or nil while a text field is edited (`TransportToolbar.tapShortcut`).
    let tapShortcut: KeyboardShortcut?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius)
        VStack(spacing: 0) {
            TopRow(patternView: patternView, engine: engine, tapShortcut: tapShortcut)
                .frame(height: Self.rowHeight)
            BottomRow(patternView: patternView, engine: engine, songMode: patternView.songMode)
                .frame(height: Self.rowHeight)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, Self.verticalPadding)
        .frame(width: Self.width)
        .background(shape.fill(Color.primary.opacity(0.07)))
        .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tempo and play mode")
    }

    /// PATTERN / SONG and TAP.
    struct TopRow: View {
        let patternView: PatternView
        let engine: SequencerEngine
        let tapShortcut: KeyboardShortcut?

        var body: some View {
            HStack(spacing: 6) {
                SongModeSwitch(patternView: patternView)
                Spacer(minLength: 0)
                // RESYNC-CRITICAL: both BPM bindings in the display must
                // route through engine.setBPM, not patternView.bpm directly.
                // setBPM writes patternView.bpm AND calls
                // resyncBPMLockedDelays so every track's BPM-locked delay
                // echo timing follows the new tempo. Bypassing setBPM
                // silently breaks delay sync on all tracks that are not
                // currently visible in the FX panel.
                TapTempoButton(bpm: Binding(get: { patternView.bpm },
                                            set: { engine.setBPM($0) }),
                               shortcut: tapShortcut, size: .mini)
            }
        }
    }

    /// BPM and the groove; in SONG also the song clock, the groove then an
    /// icon (its value in the tooltip and the accessibility value).
    struct BottomRow: View {
        let patternView: PatternView
        let engine: SequencerEngine
        let songMode: Bool

        var body: some View {
            HStack(spacing: 8) {
                // RESYNC-CRITICAL: route through engine.setBPM (see TopRow).
                BPMControl(bpm: Binding(get: { patternView.bpm },
                                        set: { engine.setBPM($0) }),
                           style: .display)
                Spacer(minLength: 0)
                if songMode {
                    SongClock(engine: engine)
                }
                GrooveMenu(patternView: patternView, showsValue: !songMode)
            }
        }
    }
}

/// The groove style menu (`PatternView.setGroove`). In PATTERN it shows
/// its value ("Straight"); in SONG, where the clock takes the room, only
/// the `music.note` icon. The groove applies in both modes.
struct GrooveMenu: View {
    let patternView: PatternView
    let showsValue: Bool

    static func tooltip(groove: String) -> String {
        "Groove style: \(groove)"
    }

    var body: some View {
        let groove = patternView.groove
        Menu {
            ForEach(Array(Const.grooveStyles.keys.sorted()), id: \.self) { name in
                Button(name) { patternView.setGroove(name) }
                    .tooltip(name)
            }
        } label: {
            if showsValue {
                Text(groove)
                    .font(.mono(.caption))
            } else {
                Image(systemName: "music.note")
            }
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel("Groove style")
        .accessibilityValue(groove)
        .tooltip(Self.tooltip(groove: groove))
    }
}

/// The display's PATTERN / SONG switch (Edit > Song Mode, Cmd+Shift+K).
/// A switch while playing takes effect at the playing pattern's pass end;
/// it is not an undo step.
struct SongModeSwitch: View {
    let patternView: PatternView

    var body: some View {
        Picker("Mode", selection: Binding(get: { patternView.songMode },
                                          set: { patternView.setSongMode($0) })) {
            Text("PATTERN").tag(false)
            Text("SONG").tag(true)
        }
        .pickerStyle(.segmented)
        .controlSize(.mini)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel("Play mode")
        .tooltip("Play the selected pattern or the song (Cmd+Shift+K)")
    }
}

/// The SONG clock, "00:41 / 01:20": the song position while the song
/// plays, else where Play starts (the selected row). Its own view, so the
/// poll's `songElapsedSamples` redraws only this, not the display or the toolbar.
struct SongClock: View {
    let engine: SequencerEngine

    var body: some View {
        let pv = engine.patternView
        let pending = pv.pending
        let stepSamples = SequencerPosition.stepSamples(bpm: pending.bpm)
        let elapsed = SongRowModel.clockElapsed(playingElapsed: engine.songElapsedSamples,
                                                song: pending.song, selected: pv.selectedSongRow,
                                                masterLength: { pending.songMasterLength(ofPattern: $0) },
                                                stepSamples: stepSamples)
        let total = pending.songTotalSamples
        // Caption, like the groove value it replaces, so the longest clock
        // (four minute digits on both sides) fits the display's width.
        Text(SongRowModel.clock(elapsedSamples: elapsed, totalSamples: total))
            .font(.mono(.caption))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize()
            .accessibilityLabel("Song time \(SongTiming.mmss(samples: elapsed)) of \(SongTiming.mmss(samples: total))")
            .tooltip("Song time: elapsed / total")
    }
}

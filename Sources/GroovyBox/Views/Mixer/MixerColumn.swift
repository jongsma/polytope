import SwiftUI

/// A track's mixer controls at the end of its grid row: level meter,
/// gain fader and pan (pan spread on multi-stem tracks), left to right.
/// The meter and the column's background are one button that selects
/// the track and opens the editor (`onOpen`); a touch on the fader or
/// pan selects the track only (`onTouch`). In assign mode the fader and
/// pan are assign targets and the meter is off limits.
struct MixerColumn: View {
    let track: String
    let patternView: PatternView
    let engine: SequencerEngine
    let onTouch: () -> Void
    let onOpen: () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.layoutProbe) private var probe

    /// Track index for LFO targets and the meter.
    private var index: Int {
        guard let i = Const.tracks.firstIndex(of: track) else {
            assertionFailure("MixerColumn: \(track) is not in Const.tracks")
            return 0
        }
        return i
    }
    private var label: String { patternView.displayName(for: track) }
    private var trackColor: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }

    /// No audio reaches the master from this lane: muted, or another
    /// track soloed. The meter and the fader dim.
    private var isSilenced: Bool {
        patternView.isMuted(track: track)
            || (patternView.anyTrackSoloed && !patternView.isSoloed(track: track))
    }

    /// Phase and Polyrhythm tracks pan their stems apart.
    private var isMultiStem: Bool {
        switch patternView.rhythmMode(for: track) {
        case .phase, .polyrhythm: return true
        default: return false
        }
    }

    var body: some View {
        ZStack {
            // Behind the controls: the meter and the background, one plain
            // button (like the name pill, so a click never reaches the
            // grid's brush).
            Button(action: onOpen) {
                HStack(spacing: 0) {
                    TrackMeter(meterUiState: engine.meterUiState, index: index)
                        .frame(width: MainWindowLayout.meterWidth, height: 6)
                        .opacity(isSilenced ? 0.35 : 1)
                        .probeFrame(LayoutProbe.meter(track))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tooltip("\(label) -- click to select and edit")
            .accessibilityLabel("\(label) level, open the editor")
            .notMappable()

            HStack(spacing: 8) {
                Color.clear
                    .frame(width: MainWindowLayout.meterWidth)
                    .allowsHitTesting(false)
                HorizontalFader(
                    value: Binding(
                        get: { patternView.gain(for: track) },
                        set: { patternView.setGain(track: track, gain: $0) }),
                    accessibilityLabel: "\(label) fader",
                    onTouch: onTouch)
                    .frame(width: MainWindowLayout.faderWidth)
                    .opacity(isSilenced ? 0.35 : 1)
                    .assignableTarget(LFOTarget(trackIndex: index, kind: .gain), engine: engine, ring: .rect)
                    .probeFrame(LayoutProbe.fader(track))
                panSlot
                    .frame(width: MainWindowLayout.panWidth)
                    .probeFrame(LayoutProbe.pan(track))
            }
        }
        .frame(width: MainWindowLayout.mixerColumnWidth)
        .frame(maxHeight: Self.height)
        .bypassedLook(
            patternView.isFXBypassed(.track(track)),
            mark: .track,
            accessibilityLabel: FXBypassText.balloonLabel(.track(track), displayName: label),
            stripes: .light)
        .probeFrame(LayoutProbe.mixer(track))
        .onAppear { probe?.mixerCallbacks[track] = (touch: onTouch, open: onOpen) }
        .onDisappear { probe?.mixerCallbacks[track] = nil }
    }

    /// No taller than the row's M / S stack (two 18 pt chips, 2 apart).
    static let height: CGFloat = 38

    @ViewBuilder
    private var panSlot: some View {
        if isMultiStem {
            PanSpreadIndicator(
                spread: Binding(
                    get: { patternView.panSpread(for: track) },
                    set: { patternView.setPanSpread(track: track, spread: $0) }),
                trackColor: trackColor,
                trackName: label,
                onTouch: onTouch)
                .assignableTarget(LFOTarget(trackIndex: index, kind: .panSpread), engine: engine, ring: .rect)
        } else {
            PanIndicator(
                pan: Binding(
                    get: { patternView.pan(for: track) },
                    set: { patternView.setPan(track: track, pan: $0) }),
                trackColor: trackColor,
                trackName: label,
                onTouch: onTouch,
                showsLabel: false)
                .assignableTarget(LFOTarget(trackIndex: index, kind: .pan), engine: engine, ring: .rect)
        }
    }
}

/// One track's level meter. Reads `MeterUiState` in its own body only,
/// so the 30 Hz meter updates re-run this view and nothing around it.
struct TrackMeter: View {
    let meterUiState: MeterUiState
    let index: Int

    var body: some View {
        let values = meterUiState.trackMeters.indices.contains(index)
            ? meterUiState.trackMeters[index] : MeterUiState.MeterValues()
        MeterView(style: .horizontal(currentDb: values.currentDb, peakHoldDb: values.peakHoldDb))
    }
}

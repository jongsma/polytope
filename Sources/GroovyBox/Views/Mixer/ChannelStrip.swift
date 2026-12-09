import SwiftUI

/// Per-track mixer channel strip. Name + M / S toggles + FX badge row +
/// vertical fader + mono peak meter + numeric dB readout + pan dial at
/// the bottom (replaced by `PanSpreadIndicator` on multi-stem tracks).
struct ChannelStrip: View {
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let trackId: String
    let meterValues: MeterUiState.MeterValues

    @Environment(\.theme) private var theme

    /// Last-active delay / reverb type per track, for the mixer's FX
    /// badges. Lets a bypass-toggle round-trip restore the user's chosen
    /// type instead of falling back to type 1. Transient (session-scoped)
    /// and independent from FXPanel's own per-track memory.
    @State private var lastDelayType: Double = 0
    @State private var lastReverbType: Double = 0

    /// Track index used for LFO bindings.
    private var modIndex: Int { Const.tracks.firstIndex(of: trackId) ?? 0 }

    var body: some View {
        VStack(spacing: 8) {
            // Name: track-coloured chip, hard-coded .black text. Track
            // colours are light-family pastels across all variants, so
            // .black reads regardless of OS appearance. Same contrast rule
            // as the selected-track chip in the main grid (see
            // UI_GUIDELINES.md "Foreground contrast on themed fills").
            Text(Const.trackLabels[trackId] ?? trackId.uppercased())
                .font(.mono(.headline, weight: .bold))
                .foregroundStyle(.black)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(theme.trackColor(trackId, custom: patternView.customColor(for: trackId)))
                )

            fxBadges
                .notMappable()

            // Fader + meter. Dimmed when the track is silenced (muted, or
            // solo is active elsewhere) so it's obvious nothing is reaching
            // the bus from this lane.
            HStack(spacing: 4) {
                VerticalFader(
                    value: Binding(
                        get: { patternView.gain(for: trackId) },
                        set: { patternView.setGain(track: trackId, gain: $0) }
                    ),
                    range: 0...1.5,
                    unityGain: 1.0,
                    accessibilityLabel: "\(Const.trackLabels[trackId] ?? trackId) fader"
                )
                .assignableTarget(LFOTarget(trackIndex: modIndex, kind: .gain), engine: engine, ring: .rect)
                MeterView(style: .mono(
                    currentDb: meterValues.currentDb,
                    peakHoldDb: meterValues.peakHoldDb
                ))
                .frame(width: 6)
            }
            .frame(maxHeight: .infinity)
            .opacity(isSilenced ? 0.35 : 1)

            // dB readout
            Text(dbLabel)
                .font(.mono(.body))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .opacity(isSilenced ? 0.5 : 1)

            // Pan slot at the bottom: dial for single-stem tracks, spread
            // indicator for multi-stem (Phase / Polyrhythm). Mutually
            // exclusive per track -- multi-stem voices ignore `pan` and
            // single-stem voices ignore `panSpread`.
            Group {
                if isMultiStem {
                    PanSpreadIndicator(
                        spread: Binding(
                            get: { patternView.panSpread(for: trackId) },
                            set: { patternView.setPanSpread(track: trackId, spread: $0) }
                        ),
                        trackColor: theme.trackColor(trackId, custom: patternView.customColor(for: trackId)),
                        trackName: Const.trackLabels[trackId] ?? trackId
                    )
                    .frame(width: 48)
                    .assignableTarget(LFOTarget(trackIndex: modIndex, kind: .panSpread), engine: engine, ring: .rect)
                } else {
                    PanIndicator(
                        pan: Binding(
                            get: { patternView.pan(for: trackId) },
                            set: { patternView.setPan(track: trackId, pan: $0) }
                        ),
                        trackColor: theme.trackColor(trackId, custom: patternView.customColor(for: trackId)),
                        trackName: Const.trackLabels[trackId] ?? trackId
                    )
                    .assignableTarget(LFOTarget(trackIndex: modIndex, kind: .pan), engine: engine, ring: .rect)
                }
            }

            muteSoloButtons
                .notMappable()
        }
        .frame(minWidth: 60, maxWidth: .infinity)
        .bypassedLook(
            patternView.isFXBypassed(.track(trackId)),
            mark: .track,
            accessibilityLabel: FXBypassText.balloonLabel(
                .track(trackId), displayName: patternView.displayName(for: trackId)),
            stripes: .light)
        .padding(.vertical, 12)
    }

    /// Compact M / S pill pair pinned to the bottom of the strip beneath
    /// the pan dial. Mute uses the destructive theme colour when active;
    /// solo uses the system .yellow (themed colours don't have a
    /// "warning" slot, and yellow is the standard DAW convention).
    @ViewBuilder
    private var muteSoloButtons: some View {
        let muted = patternView.isMuted(track: trackId)
        let soloed = patternView.isSoloed(track: trackId)
        HStack(spacing: 4) {
            chip(label: "M",
                 active: muted,
                 activeFill: theme.destructive,
                 accessibilityLabel: "Mute \(Const.trackLabels[trackId] ?? trackId)") {
                patternView.toggleMuted(track: trackId)
            }
            chip(label: "S",
                 active: soloed,
                 activeFill: .yellow,
                 accessibilityLabel: "Solo \(Const.trackLabels[trackId] ?? trackId)") {
                patternView.toggleSoloed(track: trackId)
            }
        }
    }

    /// FX bypass badges stacked vertically (FLT / CRSH / STUT / DLY /
    /// RVB). Each pill matches the track-name pill's typography and
    /// padding; the active ones fill in the track colour, the bypassed
    /// ones use a dim neutral fill. Tapping toggles bypass and pushes the
    /// change to the audio engine, so the user can mute reverb on the
    /// snare etc. from the mixer without opening the editor panel.
    @ViewBuilder
    private var fxBadges: some View {
        let fx = patternView.trackFX(trackId)
        VStack(spacing: 4) {
            fxBadge(label: "FLT", active: fx.filterOn) {
                toggleFlag(\.filterOn)
            }
            fxBadge(label: "CRSH", active: fx.crushOn) {
                toggleFlag(\.crushOn)
            }
            fxBadge(label: "STUT", active: fx.stutterOn) {
                toggleFlag(\.stutterOn)
            }
            fxBadge(label: "DLY", active: Int(fx.delayType) > 0) {
                toggleDelayBypass()
            }
            fxBadge(label: "RVB", active: Int(fx.reverbType) > 0) {
                toggleReverbBypass()
            }
        }
    }

    private func fxBadge(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.mono(.callout, weight: .bold))
                .foregroundStyle(active ? .black : Color.secondary.opacity(0.5))
                .lineLimit(1)
                .frame(width: 44, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(active ? theme.trackColor(trackId, custom: patternView.customColor(for: trackId)) : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .tooltip(active ? "Bypass \(label)" : "Enable \(label)")
        .accessibilityLabel("\(label) on \(Const.trackLabels[trackId] ?? trackId)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func toggleFlag(_ key: WritableKeyPath<TrackFXUIState, Bool>) {
        var st = patternView.trackFX(trackId)
        st[keyPath: key].toggle()
        patternView.setTrackFX(trackId, st)
        guard let idx = patternView.pending.trackIndex(for: trackId) else { return }
        engine.setTrackFX(index: idx, controls: st.fxControls)
    }

    private func toggleDelayBypass() {
        var st = patternView.trackFX(trackId)
        let current = st.delayType
        if Int(current) > 0 {
            lastDelayType = current
            st.delayType = 0
        } else {
            st.delayType = lastDelayType > 0 ? lastDelayType : 1
        }
        patternView.setTrackFX(trackId, st)
        guard let idx = patternView.pending.trackIndex(for: trackId) else { return }
        engine.setTrackDelay(index: idx, type: Int(st.delayType),
                             params: st.delayParams(bpm: patternView.bpm))
    }

    private func toggleReverbBypass() {
        var st = patternView.trackFX(trackId)
        let current = st.reverbType
        if Int(current) > 0 {
            lastReverbType = current
            st.reverbType = 0
        } else {
            st.reverbType = lastReverbType > 0 ? lastReverbType : 1
        }
        patternView.setTrackFX(trackId, st)
        guard let idx = patternView.pending.trackIndex(for: trackId) else { return }
        engine.setTrackReverb(index: idx, type: Int(st.reverbType),
                              params: st.reverbParams)
    }

    private func chip(
        label: String,
        active: Bool,
        activeFill: Color,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.mono(.callout, weight: .bold))
                .foregroundStyle(active ? .black : Color.secondary)
                .frame(width: 22, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(active ? activeFill : Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// True when no audio is reaching the master from this lane. The fader
    /// + meter dim to make this state obvious in the mixer.
    private var isSilenced: Bool {
        if patternView.isMuted(track: trackId) { return true }
        if patternView.anyTrackSoloed && !patternView.isSoloed(track: trackId) {
            return true
        }
        return false
    }

    private var isMultiStem: Bool {
        let mode = patternView.rhythmMode(for: trackId)
        switch mode {
        case .phase, .polyrhythm: return true
        default: return false
        }
    }

    private var dbLabel: String {
        let gain = patternView.gain(for: trackId)
        guard gain > 0 else { return "-inf dB" }
        let db = 20 * log10f(gain)
        return String(format: "%+.1f dB", db)
    }
}

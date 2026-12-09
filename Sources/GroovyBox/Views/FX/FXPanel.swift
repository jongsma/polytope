import SwiftUI

struct FXPanel: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    let onFXChanged: (Int, FXControls) -> Void
    let onMasterFXChanged: (FXControls) -> Void
    let onDynamicsChanged: ([String: Double]) -> Void
    let onDelayChanged: (Int, Int, [String: Double]) -> Void
    let onReverbChanged: (Int, Int, [String: Double]) -> Void
    let onAnalogChanged: ([String: Double]) -> Void
    let masterBusChain: MasterBusChain
    @Bindable var engine: SequencerEngine
    /// MASTER (true) or TRACK view; owned by `EditorPanel` so its "?" can
    /// open the master bus chapter.
    @Binding var showMaster: Bool

    // Last-active reverb type per track (ReverbSection is recreated on
    // TRACK/MASTER toggles, so the restore memory lives here).
    @State private var lastReverbType: [String: Double] = [:]

    // Last-active delay type per track (DelaySection is recreated on
    // TRACK/MASTER toggles, so the restore memory lives here).
    @State private var lastDelayType: [String: Double] = [:]

    // Master analog sections (tape / transformer / valve / console bus).
    @State private var analog = MasterAnalogUIState()

    @Environment(\.theme) private var theme

    private var color: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }

    /// BYPASS follows the view: MASTER bypasses the master FILTER / CRUSH /
    /// STUTTER, TRACK bypasses every FX of the selected track.
    private var bypassScope: FXBypassScope { showMaster ? .master : .track(track) }

    private var fxTrack: String { showMaster ? PatternView.masterFXKey : track }

    var body: some View {
        panelContent
            // Equality-gated observer: any write to the current track's
            // TrackFXUIState (from this panel's sections or from
            // ChannelStrip) pushes only the payload groups that changed.
            // Section views are pure state editors -- all engine pushes
            // happen in these onChange handlers.
            .onChange(of: patternView.trackFX(track)) { old, new in
                if !old.fxGroupEquals(new) { pushState() }
                if !old.delayGroupEquals(new) { pushDelayState() }
                if !old.reverbGroupEquals(new) { pushReverbState() }
            }
            .onChange(of: patternView.trackFX(PatternView.masterFXKey)) { old, new in
                if !old.fxGroupEquals(new) { pushMasterState() }
            }
            // NOTE: the BPM-change observer that was here (FXPanel.swift ~line 49)
            // has been removed.  It only re-synced the VISIBLE track, leaving all
            // other sync-locked tracks with stale ms after a BPM change (2026-06-12
            // audit).  The observer is now centralised in SequencerEngine.setBPM ->
            // resyncBPMLockedDelays, which iterates every track unconditionally.
            .onChange(of: analog) { pushAnalogState() }
            // Hydrate analog @State from the engine cache so a panel rebuild
            // (TRACK/MASTER toggle, tab switch, close/reopen) shows the user's
            // real last-pushed stage state -- not the cold MasterAnalogUIState
            // defaults (which would render every analog stage as BYPASS even
            // when a stage is active in the engine).  Reads FROM the engine.
            //
            // No-re-push reasoning: assigning `analog` fires `onChange(of:
            // analog)` -> pushAnalogState() -> onAnalogChanged(toParams()).
            // The values come straight from the engine's cache, so the merge
            // in setAnalogParams writes back identical numbers -- idempotent.
            // On a cold start the cache is empty and MasterAnalogUIState(
            // fromParams:) yields the defaults, so `analog` is unchanged and
            // onChange does not even fire.
            .onAppear {
                analog = MasterAnalogUIState(fromParams: engine.analogParamsCache)
            }
            // Same after a preset or session load replaced the master bus
            // while this panel is open.
            .onChange(of: engine.masterBusLoadGeneration) {
                analog = MasterAnalogUIState(fromParams: engine.analogParamsCache)
            }
            // LFO targets are per-track; in MASTER view the FILTER /
            // CRUSH edits push to the master bus instead, so assign-mode
            // forces the TRACK view.
            .onChange(of: engine.modAssign.assigning, initial: true) { _, new in
                guard new != nil else { return }
                showMaster = false
            }
    }

    @ViewBuilder
    private var panelContent: some View {
        HStack(alignment: .top, spacing: 12) {
            modeAndBypassStack
                .padding(.leading, 24)
                .padding(.vertical, 16)

            Divider()

            // Edge fades and hover arrows page the row when it overflows
            // (`OverflowRow`); no scroll bar, to match the Sound row.
            OverflowRow {
                fxScrollContent
                    .padding(.vertical, 16)
                    .padding(.trailing, 32)
            }
        }
        // Lock the row's vertical size to its natural content height.
        // Without this, the inner ScrollView's vertical flexibility leaks
        // up and the HStack stretches to fill whatever the editor offers,
        // leaving empty chrome below the section knobs.
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var modeAndBypassStack: some View {
        VStack(spacing: 6) {
            Button {
                showMaster = false
            } label: {
                Text("TRACK")
                    .font(.mono(.subheadline, weight: .bold))
                    .foregroundStyle(!showMaster ? .black : Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(!showMaster ? color : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)

            Button {
                showMaster = true
            } label: {
                Text("MASTER")
                    .font(.mono(.subheadline, weight: .bold))
                    .foregroundStyle(showMaster ? .black : Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(showMaster ? theme.accent : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .notMappable()
            // Shows whenever the master is bypassed, in both views.
            .overlay(alignment: .topTrailing) {
                BypassedBalloon(mark: .master)
                    .offset(x: 6, y: -6)
                    .opacity(patternView.masterFXBypassed ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(FXBypassText.balloonLabel(
                        .master, displayName: patternView.displayName(for: track)))
                    .accessibilityHidden(!patternView.masterFXBypassed)
            }

            let bypassed = patternView.isFXBypassed(bypassScope)
            let bypassTip = FXBypassText.buttonTooltip(
                bypassScope, displayName: patternView.displayName(for: track), bypassed: bypassed)
            Button {
                engine.toggleFXBypass(bypassScope)
            } label: {
                Text("BYPASS")
                    .font(.mono(.subheadline, weight: .bold))
                    .foregroundStyle(bypassed ? .black : Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(bypassed ? theme.destructive : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .notMappable()
            .tooltip(bypassTip)
            .accessibilityLabel(bypassTip)
            .accessibilityAddTraits(bypassed ? .isSelected : [])
        }
        .fixedSize()
    }

    @ViewBuilder
    private var fxScrollContent: some View {
        // .top alignment keeps every section's pill row at the same Y; the
        // dividers expand to the tallest section's height so short/disabled
        // sections (e.g. delay or reverb set to Off) don't collapse toward
        // the middle of the row.
        HStack(alignment: .top, spacing: 24) {
            // The bypassable group. The look sits inside the row's padding,
            // so the balloon's (+6, -6) offset is not clipped by the scroll view.
            HStack(alignment: .top, spacing: 24) {
                FilterSection(track: fxTrack, trackIndex: trackIndex,
                              patternView: patternView, engine: engine, color: color,
                              isMasterView: showMaster)
                Divider()
                CrushSection(track: fxTrack, trackIndex: trackIndex,
                             patternView: patternView, engine: engine, color: color,
                             isMasterView: showMaster)
                Divider()
                StutterSection(track: fxTrack, trackIndex: trackIndex,
                               patternView: patternView, engine: engine, color: color,
                               isMasterView: showMaster)
                if !showMaster {
                    Divider()
                    DelaySection(track: track, trackIndex: trackIndex,
                                 patternView: patternView, engine: engine, color: color,
                                 assigning: !showMaster,
                                 lastDelayType: $lastDelayType)
                }
                if !showMaster {
                    Divider()
                    ReverbSection(track: track, trackIndex: trackIndex,
                                  patternView: patternView, engine: engine, color: color,
                                  assigning: !showMaster,
                                  lastReverbType: $lastReverbType)
                }
            }
            .bypassedLook(
                patternView.isFXBypassed(bypassScope),
                mark: showMaster ? .master : .track,
                accessibilityLabel: FXBypassText.balloonLabel(
                    bypassScope, displayName: patternView.displayName(for: track)),
                dims: true)
            if showMaster {
                Divider()
                DynamicsPanel(
                    chain: masterBusChain,
                    engine: engine,
                    defaultLimiterCeiling: Double(Preferences.shared.safetyClipCeiling),
                    onChanged: onDynamicsChanged)
                Divider()
                TapeSection(analog: $analog)
                Divider()
                XformSection(analog: $analog)
                Divider()
                ValveSection(analog: $analog)
                Divider()
                BusSection(analog: $analog)
            }
        }
    }

    private func pushDelayState() {
        let st = patternView.trackFX(track)
        onDelayChanged(trackIndex, Int(st.delayType), st.delayParams(bpm: patternView.bpm))
    }

    private func pushReverbState() {
        let st = patternView.trackFX(track)
        onReverbChanged(trackIndex, Int(st.reverbType), st.reverbParams)
    }

    private func pushAnalogState() {
        onAnalogChanged(analog.toParams())
    }

    private func pushState() {
        onFXChanged(trackIndex, patternView.trackFX(track).fxControls)
    }

    private func pushMasterState() {
        // setMasterFX gates on the bypass flag; no view-level guard.
        onMasterFXChanged(patternView.trackFX(PatternView.masterFXKey).fxControls)
    }
}


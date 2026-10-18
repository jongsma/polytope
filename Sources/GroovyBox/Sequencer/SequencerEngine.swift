import AVFoundation
import Foundation

@Observable
final class SequencerEngine: @unchecked Sendable {
    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?

    // Double-buffered pattern state
    private var activePattern = SequencerPattern()
    private var _needsSwap = false

    private var trackFX: [FXState] = (0..<Const.tracks.count).map { _ in FXState() }
    /// Pre-allocated per-track LFO offset table. The render callback
    /// zeroes it at the top of each block, then enabled LFO bindings add
    /// their offsets into it. See `ModOffsetTable`.
    private let modTable = ModOffsetTable(trackCount: Const.tracks.count)
    /// Per-track mix-modulation ramps, carried across blocks for continuity.
    private var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
    private var trackDelays: [DelayProcessor] = (0..<Const.tracks.count).map { _ in DelayProcessor() }
    private var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }
    private var masterFX = FXState()
    let filterBank = FilterBank(sampleRate: Const.sampleRate)
    var masterBusChain = MasterBusChain()
    /// Global LFO bank for the modulation system. Four fixed instances;
    /// each carries a `bindings` array that maps it to per-track FX
    /// parameters with configurable depth.
    ///
    /// Observation flows through the `LFO` class itself: user-facing
    /// fields are observed; `phase` / `sampleHoldValue` are
    /// `@ObservationIgnored` so the audio thread can mutate them
    /// without triggering SwiftUI invalidation. The engine's array
    /// of references doesn't need `@ObservationIgnored` because
    /// per-element class-property mutations don't fire array-level
    /// observation.
    var lfos: [LFO] = (0..<4).map { _ in LFO() }
    private var trackBufL: [[Float]] = (0..<Const.tracks.count).map { _ in [Float](repeating: 0, count: 1024) }
    private var trackBufR: [[Float]] = (0..<Const.tracks.count).map { _ in [Float](repeating: 0, count: 1024) }

    // Scratch buffers for block pipeline
    private var masterL = [Float](repeating: 0, count: 1024)
    private var masterR = [Float](repeating: 0, count: 1024)

    // MARK: - Master bus param caches (UI thread only)
    //
    // These dicts accumulate every key-value pair ever pushed via
    // setDynamicsParams / setAnalogParams.  Merging with the new dict
    // (keeping the new value on conflicts) means the cache always holds the
    // most recent user setting for every key that has been set at least once.
    //
    // The caches are read only in rebuildMasterChain(), which is also
    // UI-thread (called from start(), which is guarded by the isReady / isPlaying
    // checks that run on the main thread).  No synchronization is needed.
    //
    // If presets ever gain master-bus params, the load path must route through
    // these setters or the next transport start reverts the loaded values.
    private var lastDynamicsParams: [String: Double] = [:]
    private var lastAnalogParams:   [String: Double] = [:]

    /// Read-only views of the master-bus param caches.  Master FX panels
    /// (`DynamicsPanel`, `FXPanel`) read these on `.onAppear` to hydrate their
    /// SwiftUI `@State` from the user's real last-pushed values after a panel
    /// rebuild, instead of resetting to cold defaults.  UI thread only.
    var dynamicsParamsCache: [String: Double] { lastDynamicsParams }
    var analogParamsCache:   [String: Double] { lastAnalogParams }

    // Lock-free per-track peak levels published from the audio callback.
    let meterState = MeterState()

    /// Slice-D modulation assign-mode state. Lives here so any view
    /// with `engine` access can read or mutate it on the main thread.
    let modAssign = ModulationAssignState()

    /// Step-back history for randomise / mutate rolls (UI state).
    let rollHistory = RollHistory()

    /// Undo / redo for pattern edits (UI state).
    let patternHistory = PatternHistory()

    /// True while undo or redo applies an entry, so the edits it makes
    /// are not recorded.
    @ObservationIgnored private var applyingHistory = false

    /// The step `recordEdit` pushed for the edit in progress, for the
    /// no-change check in `finishEdit`.
    @ObservationIgnored private var lastRecorded: PatternHistoryEntry?

    /// The last copied track, for paste.
    var clipboard: TrackClipboard?

    /// Slice-E lock-free modulation snapshot. Audio writes per block;
    /// FX-panel knobs read at display refresh via `TimelineView`.
    let modMonitor = ModulationMonitorState()
    /// Live LFO phases and bar position for the LFO panel display.
    let lfoMonitor = LFOMonitorState()

    // UI-side smoothed meter values; observed by MixerWindow.
    let meterUiState: MeterUiState

    // Playback position
    private var position = SequencerPosition()

    // Publishes each track's calibrated streamed setup into `streaming`.
    private(set) var setupPublisher: StreamedSetupPublisher?

    /// C++ streaming voice pool that plays every voice. The setup publisher
    /// publishes calibrated track setups into it; the render callback
    /// triggers and renders its voices.
    let streaming = StreamingVoices(sampleRate: Const.sampleRate)

    // Public observable state
    let patternView: PatternView
    var isPlaying = false
    var currentStep = -1
    var masterVolume: Float = 0.8 {
        didSet { audioEngine.mainMixerNode.outputVolume = masterVolume }
    }

    var isReady = false

    init() {
        self.patternView = PatternView()
        self.meterUiState = MeterUiState(meterState: meterState)
        patternView.onDriftInputsChanged = { [weak self] track in
            self?.republishSetup(track: track)
        }
        patternView.onEngineReplaced = { [weak self] track in
            self?.engineReplaced(track: track)
        }
        patternView.onWillEdit = { [weak self] edit in
            self?.recordEdit(edit)
        }
        patternView.onDidEdit = { [weak self] in
            self?.finishEdit()
        }
    }

    /// Set by the first `initBridge()` call. A reopened main window
    /// (after close, or via "+ Add binding" in the LFO window) runs
    /// ContentView's `onAppear` again; without this guard that would
    /// reset every track's synth params to engine defaults and rebuild
    /// the setup publisher.
    @ObservationIgnored private var bridgeInitialized = false

    /// Initialize synth engines, load defaults, then calibrate and publish
    /// every track's streamed setup (`publishAll`) on a global background
    /// queue; `isReady` is set on the main queue when that finishes, and
    /// the UI gates on it.
    func initBridge() {
        guard !bridgeInitialized else { return }
        bridgeInitialized = true
        // Warm lazy static globals here, off the audio thread: lazy global
        // init can allocate, and the render callback reaches these via
        // ModTarget.knob/modulated.
        _ = DelayDivision.all.count
        _ = ModTarget.implemented.count
        _ = FXModulation.zero
        // FDN / Diffusion first read these in process() (their inits do
        // not), and a size change (now every block under SIZE modulation)
        // re-reads them there.
        _ = ReverbPrimes.fdnBaseLengths.count
        _ = ReverbPrimes.diffusionCombLengths.count
        _ = ReverbPrimes.diffusionAllpassLengths.count
        // The callback looks up streamed tonal steps' note indices here.
        _ = StreamedEngines.noteIndex.count
        patternView.fillMissingDefaultsFromEngines()
        let publisher = attachSetupPublisher()
        let tracks = patternView.pending.tracks
        let params = patternView.params
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            publisher.publishAll(tracks: tracks, userParams: params)
            DispatchQueue.main.async {
                self?.isReady = true
            }
        }
    }

    /// Create the setup publisher, wired to `streaming`, and make it this
    /// engine's `setupPublisher`. `initBridge` calls it before publishing
    /// every track; tests call it to publish synchronously without the
    /// background `publishAll`.
    @discardableResult
    func attachSetupPublisher() -> StreamedSetupPublisher {
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        setupPublisher = publisher
        return publisher
    }

    // MARK: - Playback

    /// Zero synced LFO phases at `start()`, before audio kicks off. The
    /// callback derives a synced phase from the grid anyway; this makes
    /// the pre-first-block phase match the grid (0), so the LFO monitor
    /// reads 0 and sample-and-hold does not see a spurious wrap on the
    /// first block. Free LFOs are left alone so toggling `enabled`
    /// doesn't snap to a stale phase.
    func resetSyncedLFOPhases() {
        for lfo in lfos where lfo.rateMode == .sync {
            lfo.phase = 0
            lfo.lastGridCycles = 0
        }
    }

    func start() {
        guard isReady, !isPlaying else { return }

        // Copy pending into active
        activePattern = patternView.pending
        position.reset(bpm: activePattern.bpm)
        resetSyncedLFOPhases()
        activePattern.recomputeGrooveSamples(stepSamples: position.stepSamples)
        position.armForStart() // force immediate step boundary at grid 0
        streaming.reset()
        _needsSwap = false
        // Read the saved safety-clip ceiling from Preferences (main-thread only
        // access -- start() is always called from the UI thread).  Pass it to
        // rebuildMasterChain so the limiter is seeded correctly before the first
        // dynamics-knob interaction.  safetyClipCeiling is already Float.
        let prefCeiling = MainActor.assumeIsolated {
            Preferences.shared.safetyClipCeiling
        }
        rebuildMasterChain(preferenceLimiterCeiling: prefCeiling)

        let maxFrames = 1024
        for t in 0..<trackBufL.count {
            if trackBufL[t].count < maxFrames {
                trackBufL[t] = [Float](repeating: 0, count: maxFrames)
                trackBufR[t] = [Float](repeating: 0, count: maxFrames)
            }
        }

        let format = AVAudioFormat(
            standardFormatWithSampleRate: Double(Const.sampleRate),
            channels: 2
        )!

        let streaming = self.streaming

        sourceNode = AVAudioSourceNode(format: format) {
            [weak self] _, _, frameCount, bufferList -> OSStatus in

            guard let self = self else { return noErr }

            // Read swap flag and snapshot atomically
            var swap = self.patternView.needsSwap
            let pendingSnapshot = self.patternView.snapshot
            var step = self.currentStep

            sequencerRender(
                buffer: bufferList,
                frameCount: Int(frameCount),
                position: &self.position,
                pattern: &self.activePattern,
                pendingPattern: pendingSnapshot,
                needsSwap: &swap,
                streaming: streaming,
                currentStep: &step,
                trackFX: &self.trackFX,
                lfos: self.lfos,
                modTable: self.modTable,
                mixRamps: &self.mixRamps,
                modMonitor: self.modMonitor,
                trackDelays: &self.trackDelays,
                trackReverbs: &self.trackReverbs,
                masterFX: &self.masterFX,
                filterBank: self.filterBank,
                masterBusChain: self.masterBusChain,
                trackBufL: &self.trackBufL,
                trackBufR: &self.trackBufR,
                masterL: &self.masterL,
                masterR: &self.masterR,
                meterState: self.meterState,
                lfoMonitor: self.lfoMonitor
            )

            if !swap {
                self.patternView.clearSwap()
            }

            if step != self.currentStep {
                DispatchQueue.main.async {
                    self.currentStep = step
                }
            }

            return noErr
        }

        audioEngine.attach(sourceNode!)
        audioEngine.connect(sourceNode!, to: audioEngine.mainMixerNode, format: format)

        do {
            try audioEngine.start()
            isPlaying = true
            meterUiState.start()
        } catch {
            print("Failed to start audio engine: \(error)")
        }
    }

    func stop() {
        isPlaying = false
        meterUiState.stop()
        meterUiState.resetAll()
        audioEngine.stop()
        if let node = sourceNode {
            audioEngine.disconnectNodeOutput(node)
            audioEngine.detach(node)
        }
        sourceNode = nil
        currentStep = -1
        meterState.resetAll()
    }

    func togglePlayback() {
        isPlaying ? stop() : start()
    }

    // MARK: - Pattern Editing

    func setStep(track: String, step: Int, active: Bool) {
        patternView.setStep(track: track, step: step, active: active)
    }

    func toggleStep(track: String, step: Int) {
        patternView.toggleCell(track: track, step: step)
    }

    func setBPM(_ bpm: Double) {
        patternView.bpm = bpm
        // Re-sync BPM-locked delays across ALL tracks whose TrackFXUIState has at
        // least one dlSync* flag enabled.
        //
        // Owner choice: SequencerEngine.setBPM is the canonical write-path for BPM
        // regardless of source (transport bar drag, tap-tempo, preset load). Placing
        // the observer here rather than in FXPanel.onChange(of: patternView.bpm)
        // ensures every track gets updated, not just the one currently visible in the
        // FX panel.  The FXPanel.onChange observer (previously FXPanel.swift line 49)
        // has been removed; this loop is now the single authoritative BPM observer for
        // delay sync.
        //
        // Thread: always UI thread (setBPM is called from TransportToolbar bindings,
        // tap-tempo, and preset load -- all UI-thread paths; see ContentView.openPreset
        // and SessionPersistence.restoreOrSeed). setTrackDelay is UI-thread-only
        // (see its implementation).
        //
        // Reverbs: reverbParams takes no bpm parameter (confirmed -- all reverb engines
        // use time-based ms or decay constants independent of tempo). No reverb resync
        // is needed here.
        resyncBPMLockedDelays(bpm: bpm)
    }

    /// Iterate all tracks; for each track whose UI state has any dlSync* flag set,
    /// recompute delayParams(bpm:) and push via setTrackDelay. Called only from setBPM.
    /// The dlSync* guard fires for sync flags on any delay type; the push is idempotent
    /// so inactive delay types ignore the new params.
    private func resyncBPMLockedDelays(bpm: Double) {
        for (trackIndex, trackName) in Const.tracks.enumerated() {
            let uiState = patternView.trackFX(trackName)
            // Skip tracks with no sync-locked delay type or sync disabled.
            guard uiState.dlSyncEuclid || uiState.dlSyncBBD || uiState.dlSyncPitch else { continue }
            let params = uiState.delayParams(bpm: bpm)
            setTrackDelay(index: trackIndex, type: Int(uiState.delayType), params: params)
        }
    }

    func setGroove(_ name: String) {
        patternView.setGroove(name)
    }

    func setGain(track: String, gain: Float) {
        patternView.setGain(track: track, gain: gain)
    }

    func clearAll() {
        patternView.clearAll()
    }

    /// Called when synth params change (from knob UI).
    func updateSynthParams(track: String, params: [String: Double]) {
        patternView.params[track] = params
        guard let idx = patternView.pending.trackIndex(for: track) else { return }
        setupPublisher?.invalidate(track: patternView.pending.tracks[idx], userParams: params)
    }

    /// Republish `track`'s setup after a drift or multi-stem mode change.
    private func republishSetup(track: String) {
        guard let idx = patternView.pending.trackIndex(for: track) else { return }
        setupPublisher?.invalidate(track: patternView.pending.tracks[idx],
                                   userParams: patternView.params[track] ?? [:])
    }

    /// Recalibrate and republish every track's streamed setup after
    /// loading a preset.
    func republishAll() {
        setupPublisher?.publishAll(tracks: patternView.pending.tracks, userParams: patternView.params)
    }

    func setTrackFX(index: Int, state: FXState) {
        guard index < trackFX.count else { return }
        trackFX[index].filterOn = state.filterOn
        trackFX[index].filterType = state.filterType
        trackFX[index].filterFreq = state.filterFreq
        trackFX[index].filterRes = state.filterRes
        trackFX[index].filterDrive = state.filterDrive
        trackFX[index].crushOn = state.crushOn
        trackFX[index].crushRate = state.crushRate
        trackFX[index].crushBits = state.crushBits
        // Reset stutter capture when length changes so new division takes
        // effect. Clear the capture count only; never reassign the buffer
        // array from the UI thread (that races with the audio callback).
        if state.stutterLen != trackFX[index].stutterLen {
            trackFX[index].stutterCaptured = false
            trackFX[index].stutterCaptureCount = 0
            trackFX[index].stutterPos = 0
        }
        trackFX[index].stutterOn = state.stutterOn
        trackFX[index].stutterLen = state.stutterLen
    }

    /// Push one track's UI FX state (filter / crusher / stutter, delay,
    /// reverb) to the audio engine. FXPanel only pushes for the track it
    /// shows; preset loads, session restore and sound presets change FX
    /// for tracks that may not be on screen, so they call this instead.
    func applyTrackFX(index: Int) {
        guard index >= 0 && index < Const.tracks.count else { return }
        let ui = patternView.trackFX(Const.tracks[index])
        setTrackFX(index: index, state: ui.toFXState())
        setTrackDelay(index: index, type: Int(ui.delayType), params: ui.delayParams(bpm: patternView.bpm))
        setTrackReverb(index: index, type: Int(ui.reverbType), params: ui.reverbParams)
    }

    /// Push every track's UI FX state to the audio engine. Call after any
    /// preset load, once BPM is set (BPM-synced delays read it).
    func applyAllTrackFX() {
        for index in Const.tracks.indices {
            applyTrackFX(index: index)
        }
        // BYPASS lives on the model: a load must not make the master audible
        // while the button still reads BYPASS.
        setMasterFX(state: patternView.masterFXBypassed
            ? FXState()
            : patternView.trackFX(PatternView.masterFXKey).toFXState())
    }

    func setTrackDelay(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackDelays.count else { return }
        trackDelays[index].updateType(type, sampleRate: Const.sampleRate)
        trackDelays[index].updateParams(params)
    }

    /// Internal test accessor: exposes the per-track delay processors so that
    /// unit tests can drive them directly without going through the audio engine.
    /// Not part of the public API; only accessible via `@testable import`.
    var testDelayProcessors: [DelayProcessor] { trackDelays }

    /// Internal test accessor: the per-track FX state the audio path
    /// reads. Only accessible via `@testable import`.
    var testTrackFXStates: [FXState] { trackFX }

    /// Internal test accessor: the master FX state the audio path reads.
    var testMasterFXState: FXState { masterFX }

    func setTrackReverb(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackReverbs.count else { return }
        trackReverbs[index].updateType(type, sampleRate: Const.sampleRate)
        trackReverbs[index].updateParams(params)
    }

    func setMasterFX(state: FXState) {
        masterFX.filterOn = state.filterOn
        masterFX.filterType = state.filterType
        masterFX.filterFreq = state.filterFreq
        masterFX.filterRes = state.filterRes
        masterFX.filterDrive = state.filterDrive
        masterFX.crushOn = state.crushOn
        masterFX.crushRate = state.crushRate
        masterFX.crushBits = state.crushBits
        if state.stutterLen != masterFX.stutterLen {
            masterFX.stutterCaptured = false
            masterFX.stutterCaptureCount = 0
            masterFX.stutterPos = 0
        }
        masterFX.stutterOn = state.stutterOn
        masterFX.stutterLen = state.stutterLen
    }

    func setDynamicsParams(_ params: [String: Double]) {
        // Merge into cache so every key ever set is remembered across rebuilds.
        // UI thread only -- no synchronization needed.
        lastDynamicsParams.merge(params) { _, new in new }
        masterBusChain.updateParams(params)
        applyBypassKeys(params, coldStart: false)
    }

    func setAnalogParams(_ params: [String: Double]) {
        // Merge into cache so every key ever set is remembered across rebuilds.
        // UI thread only -- no synchronization needed.
        lastAnalogParams.merge(params) { _, new in new }
        masterBusChain.updateParams(params)
        applyBypassKeys(params, coldStart: false)
    }

    // MARK: - Bypass routing helper

    /// Applies any `*_bypass` keys in `params` to their owning effects;
    /// effects whose key is absent keep their current state.  When
    /// `coldStart` is true, effects with no cached key get their
    /// `defaultBypassed` state instead (analog stages default bypassed,
    /// dynamics default active -- matching `MasterAnalogUIState` cold state).
    /// Effects that have no `bypassParamKey` (the safety limiter) are never
    /// touched regardless of `coldStart`.
    private func applyBypassKeys(_ params: [String: Double], coldStart: Bool) {
        for effect in masterBusChain.effects {
            guard let key = effect.bypassParamKey else { continue }
            let wasBypassed = effect.bypass
            if let v = params[key] {
                effect.bypass = v > 0.5
            } else if coldStart {
                effect.bypass = effect.defaultBypassed
            }
            // Un-bypass false-edge (bypassed -> active): reset the stage so it
            // resumes from silence rather than frozen envelope/filter/flux
            // state -- no tail from a previous loud passage bleeding through on
            // re-enable (TODO 65).  Reset ONLY on the transition, never on a
            // plain param update or a stays-active push, so steady-state
            // processing is untouched.  coldStart skips this: a freshly rebuilt
            // chain already starts from zeroed state.
            if !coldStart, wasBypassed, !effect.bypass {
                effect.reset()
            }
        }
    }

    // MARK: - Master bus chain rebuild

    /// Rebuild the master bus effects array with fresh instances, then re-apply
    /// any params that were previously pushed via setDynamicsParams /
    /// setAnalogParams (the `lastDynamicsParams` / `lastAnalogParams` caches).
    ///
    /// Called from start() on every transport start.  Also called directly from
    /// tests (hence `internal` rather than `private`) so the rebuild path is
    /// testable without an AVAudioEngine session.
    ///
    /// `preferenceLimiterCeiling`: when non-nil, used to seed the limiter ceiling
    /// if no `lim_ceiling` key exists in the dynamics cache (i.e. the user has
    /// never touched a dynamics knob).  Callers on the main thread should pass
    /// `Preferences.shared.safetyClipCeiling`.  Tests pass their own isolated
    /// value.  Defaults to `nil`, which applies -0.3 dBFS (the factory default)
    /// when no cached value exists.
    ///
    /// UI thread only.
    func rebuildMasterChain(preferenceLimiterCeiling: Float? = nil) {
        masterBusChain.effects = [
            BusCompressor(),
            TapeMachine(sampleRate: Const.sampleRate),
            TransformerSaturation(sampleRate: Const.sampleRate),
            ValveAmplifier(sampleRate: Const.sampleRate),
            ConsoleBusAccumulation(sampleRate: Const.sampleRate),
            BusLimiter()
        ]

        // Re-apply cached dynamics params if any have been set.
        // If lim_ceiling was never pushed by the UI, seed it from the preference
        // ceiling (if provided) so the limiter honours the user's saved safety
        // ceiling from first use.
        var dynamicsToApply = lastDynamicsParams
        if dynamicsToApply["lim_ceiling"] == nil, let ceiling = preferenceLimiterCeiling {
            dynamicsToApply["lim_ceiling"] = Double(ceiling)
        }
        if !dynamicsToApply.isEmpty {
            masterBusChain.updateParams(dynamicsToApply)
        }

        // Re-apply bypass state from both caches using the cold-start path so
        // that effects with no cached key receive their protocol-defined default
        // (dynamics active, analog stages bypassed -- matching MasterAnalogUIState
        // cold state).  The limiter has no bypassParamKey and is never touched.
        let mergedBypassParams = lastDynamicsParams.merging(lastAnalogParams) { _, new in new }
        applyBypassKeys(mergedBypassParams, coldStart: true)

        // Re-apply cached analog params if any have been set.
        if !lastAnalogParams.isEmpty {
            masterBusChain.updateParams(lastAnalogParams)
        }
    }

    /// Switch synth engine for a track and re-render its sample.
    func setEngine(track: String, engine: any SynthEngine) {
        patternView.setEngine(track: track, engine: engine)
        engineReplaced(track: track)
    }

    /// Post-switch work after `track`'s engine was replaced (`setEngine`,
    /// or PatternView's CAPCOM rename via `onEngineReplaced`): clear its
    /// sound roll history, re-resolve synth LFO slots for the new engine
    /// and republish its setup.
    private func engineReplaced(track: String) {
        rollHistory.clearSound(track: track)
        resolveSynthSlots()
        guard let idx = patternView.pending.trackIndex(for: track) else { return }
        setupPublisher?.invalidate(track: patternView.pending.tracks[idx],
                                userParams: patternView.params[track] ?? [:])
    }

    /// Resolve every `.synth` binding's `synthSlot` (and the `synthEngine`
    /// it indexes, ruling J) from its `param` and the bound track's current
    /// engine (`StreamedEngines.slotKeys`); -1
    /// when the engine is not streamed or lacks the key, which keeps the
    /// binding but makes it inactive. Main thread only: each LFO's
    /// `bindings` array is rebuilt and assigned once (one CoW swap the
    /// audio thread picks up on its next block), and only when a slot
    /// actually changed. Call after anything that changes bindings or a
    /// track's engine.
    func resolveSynthSlots() {
        for lfo in lfos {
            var bindings = lfo.bindings
            var changed = false
            for i in bindings.indices where bindings[i].target.kind == .synth {
                if StreamedEngines.resolve(&bindings[i].target, in: patternView.pending) {
                    changed = true
                }
            }
            if changed { lfo.bindings = bindings }
        }
    }

    /// Load a saved sound onto `track`: switch to the sound's engine, set
    /// its params (engine defaults overlaid with the saved values; keys
    /// the engine does not have are dropped, values are clamped to the
    /// engine's ranges), replace the track FX, push the FX to the audio
    /// engine and re-render the track once. Pattern, notes, mix, colour,
    /// name and LFO bindings are left alone.
    /// Returns false, changing nothing, if the engine or track is unknown.
    @discardableResult
    func applySound(_ sound: SoundPreset, to track: String) -> Bool {
        guard let synth = SynthEngines.all.first(where: { $0.name == sound.engineName }),
              let idx = patternView.pending.trackIndex(for: track) else { return false }

        patternView.setEngine(track: track, engine: synth)
        let known = ParamMigration.migrate(engineName: sound.engineName, params: sound.synthParams)
            .filter { synth.defaultParams[$0.key] != nil }
        patternView.params[track] = synth.sanitisedParams(
            synth.defaultParams.merging(known) { _, saved in saved })
        patternView.setTrackFX(track, sound.fx)
        applyTrackFX(index: idx)
        resolveSynthSlots()
        setupPublisher?.invalidate(track: patternView.pending.tracks[idx],
                                userParams: patternView.params[track] ?? [:])
        rollHistory.clearSound(track: track)
        return true
    }

    // MARK: - Randomise / mutate

    /// Roll the synth params of `track`. Engine, FX, level and pan are
    /// untouched; the previous params go onto the sound history.
    func rollSound(track: String, kind: RollKind) {
        var rng = SystemRandomNumberGenerator()
        rollSound(track: track, kind: kind, using: &rng)
    }

    func rollSound<R: RandomNumberGenerator>(track: String, kind: RollKind, using rng: inout R) {
        guard let params = patternView.params[track], !params.isEmpty else { return }
        let rolled = SoundRandomiser.roll(kind, params: params,
                                          ranges: patternView.paramRanges[track] ?? [:],
                                          discrete: patternView.discreteParams(for: track),
                                          using: &rng)
        rollHistory.pushSound(params, track: track)
        updateSynthParams(track: track, params: rolled)
    }

    func stepBackSound(track: String) {
        guard let params = rollHistory.popSound(track: track) else { return }
        // Engine swapped since the roll (e.g. CAPCOM): the old params do not fit.
        guard let current = patternView.params[track], Set(current.keys) == Set(params.keys) else {
            rollHistory.clearSound(track: track)
            return
        }
        updateSynthParams(track: track, params: params)
    }

    /// Roll the pattern of `track` within its current rhythm mode; the
    /// pattern length never changes.
    func rollPattern(track: String, kind: RollKind) {
        var rng = SystemRandomNumberGenerator()
        rollPattern(track: track, kind: kind, using: &rng)
    }

    func rollPattern<R: RandomNumberGenerator>(track: String, kind: RollKind, using rng: inout R) {
        guard let snapshot = patternView.patternSnapshot(track: track) else { return }
        let rolled = PatternRandomiser.roll(kind, snapshot, stepCount: patternView.stepCount, using: &rng)
        rollHistory.pushPattern(snapshot, track: track)
        patternView.restorePattern(track: track, rolled,
                                   editName: kind == .mutate ? "Mutate" : "Randomise")
    }

    /// Restore the pattern from before the last roll. Snapshots equal to
    /// the current pattern (a roll since undone with Cmd+Z) are skipped;
    /// if only those remain, nothing changes.
    func stepBackPattern(track: String) {
        guard let current = patternView.patternSnapshot(track: track) else { return }
        while let snapshot = rollHistory.popPattern(track: track) {
            if snapshot == current { continue }
            patternView.restorePattern(track: track, snapshot, exactSteps: true, editName: "Back")
            return
        }
    }

    // MARK: - Pattern undo / redo

    /// Save the state `e` is about to change, unless it folds into the
    /// last undo step. Wired as `patternView.onWillEdit`.
    func recordEdit(_ e: PatternEdit) {
        guard !applyingHistory else { return }
        lastRecorded = nil
        let now = Date()
        guard patternHistory.shouldRecord(e, now: now) else {
            // Folded into the last step: it takes the latest name, so a
            // stroke that grows past one cell reads "Brush".
            patternHistory.renameLast(e.name)
            return
        }
        let entry = currentEntry(name: e.name, tracks: e.tracks,
                                 sounds: e.includesSound ? e.tracks : [])
        patternHistory.push(entry, key: e.coalesceKey, now: now)
        lastRecorded = entry
    }

    /// End of an edit that `recordEdit` pushed: if it changed nothing
    /// (same pattern, sounds and length as the saved step), take the step
    /// back so redo survives. Wired as `patternView.onDidEdit`.
    func finishEdit() {
        guard !applyingHistory, let entry = lastRecorded else { return }
        lastRecorded = nil
        if inverse(of: entry) == entry { patternHistory.discardLastPush() }
    }

    func undo() {
        guard let entry = patternHistory.popUndo() else { return }
        patternHistory.pushRedo(inverse(of: entry))
        apply(entry)
    }

    func redo() {
        guard let entry = patternHistory.popRedo() else { return }
        patternHistory.pushUndoKeepingRedo(inverse(of: entry))
        apply(entry)
    }

    var canPaste: Bool { clipboard != nil }

    /// Copy `track`'s pattern and sound (a value copy).
    func copyTrack(_ track: String) {
        guard let pattern = patternView.trackPattern(track) else { return }
        clipboard = TrackClipboard(
            pattern: pattern,
            sound: TrackSound(engineName: patternView.engineName(for: track),
                              params: patternView.params[track] ?? [:]))
    }

    /// Replace `track`'s pattern and sound with the clipboard, as one
    /// undo step. Mix, FX, name and colour stay.
    func pasteTrack(_ track: String) {
        guard let clip = clipboard,
              patternView.pending.trackIndex(for: track) != nil,
              SynthEngines.named(clip.sound.engineName) != nil else { return }
        recordEdit(PatternEdit(name: "Paste Track", tracks: [track],
                               coalesceKey: nil, includesSound: true))
        let was = applyingHistory
        applyingHistory = true
        applyTrackSound(track: track, clip.sound)
        patternView.applyTrackPattern(track, clip.pattern)
        applyingHistory = was
        rollHistory.bumpPatternRevision(track: track)
        finishEdit()
    }

    /// Reset `track`'s pattern to an empty Manual one (undoable).
    func clearPattern(_ track: String) {
        patternView.clearPattern(track)
        rollHistory.bumpPatternRevision(track: track)
    }

    /// Put a saved sound back on `track`: its engine and params, then the
    /// usual post-switch work. Unknown engines are ignored.
    func applyTrackSound(track: String, _ sound: TrackSound) {
        guard let synth = SynthEngines.named(sound.engineName) else { return }
        patternView.setEngine(track: track, engine: synth)
        patternView.params[track] = synth.sanitisedParams(sound.params)
        engineReplaced(track: track)
    }

    private func currentEntry(name: String, tracks: [String], sounds: [String]) -> PatternHistoryEntry {
        var patterns: [String: TrackPatternState] = [:]
        for track in tracks {
            patterns[track] = patternView.trackPattern(track)
        }
        var trackSounds: [String: TrackSound] = [:]
        for track in sounds {
            trackSounds[track] = TrackSound(engineName: patternView.engineName(for: track),
                                            params: patternView.params[track] ?? [:])
        }
        return PatternHistoryEntry(name: name, stepCount: patternView.stepCount,
                                   tracks: patterns, sounds: trackSounds)
    }

    /// The current state of what `entry` restores, for the other stack.
    private func inverse(of entry: PatternHistoryEntry) -> PatternHistoryEntry {
        currentEntry(name: entry.name, tracks: Array(entry.tracks.keys),
                     sounds: Array(entry.sounds.keys))
    }

    private func apply(_ entry: PatternHistoryEntry) {
        applyingHistory = true
        defer { applyingHistory = false }
        if entry.stepCount != patternView.stepCount {
            patternView.setStepCount(entry.stepCount)
        }
        for (track, state) in entry.tracks {
            patternView.applyTrackPattern(track, state)
            rollHistory.bumpPatternRevision(track: track)
        }
        for (track, sound) in entry.sounds {
            applyTrackSound(track: track, sound)
        }
    }

    // MARK: - Offline render (export with FX)

    /// Render selected tracks with the full live FX chain applied.
    /// Pauses the audio engine around the offline DSP so the live
    /// render callback does not race on shared processor state; resets
    /// per-track / master FX state before and after so any live
    /// artifacts do not bleed into the export and playback restarts
    /// clean.
    ///
    /// The caller is responsible for restarting playback (via `start()`)
    /// if desired. Audio remains paused on return.
    func offlineRenderWithFX(
        pattern: SequencerPattern,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int
    ) -> StereoBuffer {
        audioEngine.pause()
        resetFXState()

        let buffer = AudioExporter.renderWithFX(
            pattern: pattern,
            trackIndices: trackIndices,
            steps: steps,
            repetitions: repetitions,
            setups: streaming.lastSetups,
            lfoConfigs: persistedLFOConfigs(),
            trackFX: &trackFX,
            trackDelays: trackDelays,
            trackReverbs: trackReverbs,
            masterFX: &masterFX,
            masterBusChain: masterBusChain,
            sampleRate: Const.sampleRate
        )

        resetFXState()
        return buffer
    }

    /// The LFO bank as presets persist it (no phase / sample-and-hold
    /// state). Used by `GroovyPreset.from` and by export.
    func persistedLFOConfigs() -> [LFOPersistedConfig] {
        lfos.map { lfo in
            LFOPersistedConfig(
                enabled: lfo.enabled,
                rateHz: lfo.rateHz,
                shape: lfo.shape,
                bindings: lfo.bindings,
                rateMode: lfo.rateMode,
                division: lfo.division,
                phaseOffset: lfo.phaseOffset,
                polarity: lfo.polarity
            )
        }
    }

    /// Reset per-track and master FX state (stutter buffers; filters are
    /// primed to their current settings, not cleared) and per-track delay / reverb internal state. Master bus
    /// chain state is left intact -- its effects are mostly stateless
    /// between buffers, and the compressor envelope recovers within one
    /// buffer of live playback.
    private func resetFXState() {
        for i in 0..<trackFX.count {
            trackFX[i].stutterCaptureCount = 0
            trackFX[i].stutterPos = 0
            trackFX[i].stutterCaptured = false
        }
        // Prime (not clear) each filter from its current settings, so live
        // playback after an export starts filtered instead of fading in.
        for i in trackFX.indices {
            filterBank.prime(channel: i, params: FXProcessor.filterParams(state: trackFX[i], modulation: nil))
        }
        filterBank.prime(channel: FilterBank.masterChannel,
                         params: FXProcessor.filterParams(state: masterFX, modulation: nil))
        masterFX.stutterCaptureCount = 0
        masterFX.stutterPos = 0
        masterFX.stutterCaptured = false
        for i in 0..<trackDelays.count { trackDelays[i].reset() }
        for i in 0..<trackReverbs.count { trackReverbs[i].reset() }
    }
}

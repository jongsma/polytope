import AVFoundation
import Foundation
import GroovyDSP

@Observable
final class SequencerEngine: @unchecked Sendable {
    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?

    // State the render callback owns and mutates. `@ObservationIgnored`:
    // an observed property's `_modify` would run the observation registrar
    // (a lock) and instantiate a key path (allocates on first use) on the
    // audio thread. No view observes these.
    @ObservationIgnored private var trackFX: [FXState] = (0..<Const.tracks.count).map { _ in FXState() }
    /// Pre-allocated per-track LFO offset table. The render callback
    /// zeroes it at the top of each block, then enabled LFO bindings add
    /// their offsets into it. See `ModOffsetTable`.
    private let modTable = ModOffsetTable(trackCount: Const.tracks.count)
    /// Per-track mix-modulation ramps, carried across blocks for continuity.
    @ObservationIgnored private var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
    @ObservationIgnored private var trackDelays: [DelayProcessor] = (0..<Const.tracks.count).map { _ in DelayProcessor() }
    @ObservationIgnored private var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }
    @ObservationIgnored private var masterFX = FXState()
    let filterBank = FilterBank(sampleRate: Const.sampleRate)
    /// Never reassigned (`rebuildMasterChain` replaces its effects), so not
    /// observed: the callback reads it without the registrar.
    @ObservationIgnored var masterBusChain = MasterBusChain()
    /// Global LFO bank for the modulation system. Four fixed instances;
    /// each carries a `bindings` array that maps it to per-track FX
    /// parameters with configurable depth.
    ///
    /// Observation flows through the `LFO` class itself: user-facing
    /// fields are observed; `phase` / `sampleHoldValue` are
    /// `@ObservationIgnored` so the audio thread can mutate them
    /// without triggering SwiftUI invalidation. The array itself is never
    /// reassigned, so it is `@ObservationIgnored`: the render callback
    /// reads it without the observation registrar or a key path.
    @ObservationIgnored var lfos: [LFO] = (0..<4).map { _ in LFO() }
    // Scratch buffers for the block pipeline, GDSP_MAX_FRAMES long (what
    // the C++ voice pool renders per call). `sequencerRender` splits a
    // longer callback into chunks of this size.
    @ObservationIgnored private var trackBufL: [[Float]] = (0..<Const.tracks.count).map { _ in [Float](repeating: 0, count: Int(GDSP_MAX_FRAMES)) }
    @ObservationIgnored private var trackBufR: [[Float]] = (0..<Const.tracks.count).map { _ in [Float](repeating: 0, count: Int(GDSP_MAX_FRAMES)) }
    @ObservationIgnored private var masterL = [Float](repeating: 0, count: Int(GDSP_MAX_FRAMES))
    @ObservationIgnored private var masterR = [Float](repeating: 0, count: Int(GDSP_MAX_FRAMES))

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
    // Presets carry these (`GroovyPreset.masterBus`); the load path
    // (`applyMasterBus`) routes through the setters so the next transport
    // start keeps the loaded values.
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

    // Playback position (render callback state).
    @ObservationIgnored private var position = SequencerPosition()

    /// `stepsElapsed` of the step the render callback last played (-1
    /// before the first), truncated to Int32, stored by the callback and
    /// read by `pollAudioThread` into `currentStepsElapsed` and
    /// `currentStep` (plan review 7). Heap-allocated once so the C atomic
    /// has a stable address.
    private let renderedElapsed: UnsafeMutablePointer<GDSPAtomic> = {
        let p = UnsafeMutablePointer<GDSPAtomic>.allocate(capacity: 1)
        p.initialize(to: GDSPAtomic(v: -1))
        return p
    }()

    // Publishes each track's calibrated streamed setup into `streaming`.
    private(set) var setupPublisher: StreamedSetupPublisher?

    /// C++ streaming voice pool that plays every voice. The setup publisher
    /// publishes calibrated track setups into it; the render callback
    /// triggers and renders its voices.
    let streaming = StreamingVoices(sampleRate: Const.sampleRate)

    // Public observable state
    let patternView: PatternView
    var isPlaying = false
    /// The master step the UI highlights (-1 when stopped). Main thread;
    /// derived from `currentStepsElapsed` by the 30 Hz poll
    /// (`pollAudioThread`) with the pending master length.
    var currentStep = -1
    /// Absolute steps since transport start of the step the callback last
    /// played (-1 when stopped). Rows derive their own step from it with
    /// `PatternView.trackStep`. Main thread; set by the poll.
    var currentStepsElapsed = -1
    /// Which 16 steps the grid, the PITCH editor and the mini lane show,
    /// and FOLLOW (R14). Session-only UI state; the poll drives Follow.
    var paging = GridPaging()
    /// The page the master playhead was on at the last poll (nil while
    /// stopped); Follow flips when it changes. Not observed, so a
    /// crossing with FOLLOW off redraws nothing.
    @ObservationIgnored private var playheadPage: Int?
    /// True while a brush drag is live: the page holds (Follow waits),
    /// so a stroke never paints steps on a page the user cannot see. The
    /// first poll after release flips to the playing page.
    @ObservationIgnored var holdsPage = false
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
        patternView.coalescedBaseMode = { [weak self] track in
            self?.patternHistory.lastUndo?.tracks[track]?.mode
        }
        meterUiState.onPoll = { [weak self] in
            self?.pollAudioThread()
        }
    }

    deinit {
        renderedElapsed.deallocate()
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
        Self.warmAudioThreadGlobals()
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

    /// Warm lazy static globals off the audio thread: lazy global init can
    /// allocate, and the render callback reaches these (via
    /// ModTarget.knob/modulated and the reverbs). `initBridge` calls it;
    /// tests that drive `sequencerRender` call it too.
    static func warmAudioThreadGlobals() {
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
        // LFO is @Observable: each observed getter the callback reads
        // (via `tick` and `accumulateLFOs`) instantiates its key path on
        // first use, about 100 allocations. Key paths are cached
        // process-wide, so reading every observed field once here warms
        // them for every LFO.
        let lfo = LFO()
        _ = (lfo.enabled, lfo.rateHz, lfo.shape, lfo.bindings.count, lfo.rateMode,
             lfo.division, lfo.phaseOffset, lfo.polarity)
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

    /// Transport setup for a start, with the audio callback not running:
    /// the pattern the first step plays, the position, the voice pool, the
    /// master chain and the scratch buffers. `start()` calls it; tests call
    /// it to drive `renderBlock` without an audio device. UI thread only.
    func prepareTransport(limiterCeiling: Float?) {
        // The first step plays the latest pending pattern, whatever was
        // published (or left dirty) while stopped.
        patternView.resetHandoff()
        position.reset(bpm: patternView.pending.bpm)
        resetSyncedLFOPhases()
        position.armForStart() // force immediate step boundary at grid 0
        streaming.reset()
        gdsp_atomic_store(renderedElapsed, -1)
        rebuildMasterChain(preferenceLimiterCeiling: limiterCeiling)
        // The scratch buffers (trackBufL/R, masterL/R) are allocated at
        // GDSP_MAX_FRAMES in init and never resized.
        settleFXSends()
    }

    /// Snap every delay and reverb send onto its target, so a bypass set
    /// while stopped is silent from the first block instead of ramping in.
    /// Only while the callback is not running.
    private func settleFXSends() {
        for d in trackDelays { d.sendGate.settle() }
        for r in trackReverbs { r.sendGate.settle() }
    }

    /// The live render callback body: one callback of `frameCount` frames
    /// into `bufferList`. Audio thread only (tests call it on their own
    /// render thread).
    /// No lock, allocation, free or dispatch: the pattern comes from the
    /// `PatternHandoff` slots, the position goes out through
    /// `renderedElapsed`.
    func renderBlock(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
        sequencerRender(
            buffer: bufferList,
            frameCount: frameCount,
            position: &position,
            patterns: patternView.handoff,
            streaming: streaming,
            trackFX: &trackFX,
            lfos: lfos,
            modTable: modTable,
            mixRamps: &mixRamps,
            modMonitor: modMonitor,
            trackDelays: &trackDelays,
            trackReverbs: &trackReverbs,
            masterFX: &masterFX,
            filterBank: filterBank,
            masterBusChain: masterBusChain,
            trackBufL: &trackBufL,
            trackBufR: &trackBufR,
            masterL: &masterL,
            masterR: &masterR,
            meterState: meterState,
            lfoMonitor: lfoMonitor
        )

        gdsp_atomic_store(renderedElapsed, Int32(truncatingIfNeeded: position.stepsElapsed))
    }

    /// The UI side of the render-callback hand-off, run by the 30 Hz meter
    /// poll (`MeterUiState.onPoll`) while playing: publishes an edit that
    /// had to wait for the callback (`PatternView.flushPublish`) and shows
    /// the step the callback last played. One source (`renderedElapsed`),
    /// so the master step and the elapsed count cannot tear (plan review
    /// 7). Main thread (a test's UI thread).
    func pollAudioThread() {
        patternView.flushPublish()
        let elapsed = Int(gdsp_atomic_load(renderedElapsed))
        let step = elapsed >= 0 ? elapsed % max(1, patternView.masterLength) : -1
        if elapsed != currentStepsElapsed { currentStepsElapsed = elapsed }
        if step != currentStep { currentStep = step }
        syncPaging(masterStep: step)
    }

    /// Show page `index` (page buttons).
    func selectPage(_ index: Int) {
        var next = paging
        next.select(index, masterLength: patternView.masterLength)
        if next != paging { paging = next }
    }

    /// FOLLOW toggle.
    func toggleFollow() {
        paging.follow.toggle()
        // On: flip to the playing page at once.
        if paging.follow { playheadPage = nil }
        if isPlaying { syncPaging(masterStep: currentStep) }
    }

    /// Move the grid's keyboard cursor column (R15); flips the page when
    /// it crosses a border. Returns the new column.
    func moveCursor(column: Int, delta: Int) -> Int {
        var next = paging
        let column = next.moveCursor(column: column, delta: delta,
                                     masterLength: patternView.masterLength,
                                     playing: isPlaying)
        if next != paging { paging = next }
        return column
    }

    /// Clamp the page to the master length and let Follow flip it. Writes
    /// the observed `paging` only when it changes, so a poll inside one
    /// page re-renders nothing.
    func syncPaging(masterStep: Int) {
        let length = patternView.masterLength
        var next = paging
        next.clamp(masterLength: length)
        if !holdsPage || masterStep < 0 {
            next.followPlayhead(masterStep: masterStep, masterLength: length,
                                playheadPage: &playheadPage)
        }
        if next != paging { paging = next }
    }

    /// The pattern the render callback plays now. Render thread only.
    var renderedPatternForTesting: SequencerPattern {
        let handoff = patternView.handoff
        return handoff.slot(handoff.acknowledged).pointee
    }

    func start() {
        guard isReady, !isPlaying else { return }

        // Read the saved safety-clip ceiling from Preferences (main-thread only
        // access -- start() is always called from the UI thread).  Pass it to
        // rebuildMasterChain so the limiter is seeded correctly before the first
        // dynamics-knob interaction.  safetyClipCeiling is already Float.
        let prefCeiling = MainActor.assumeIsolated {
            Preferences.shared.safetyClipCeiling
        }
        prepareTransport(limiterCeiling: prefCeiling)

        let format = AVAudioFormat(
            standardFormatWithSampleRate: Double(Const.sampleRate),
            channels: 2
        )!

        sourceNode = AVAudioSourceNode(format: format) {
            [weak self] _, _, frameCount, bufferList -> OSStatus in
            self?.renderBlock(bufferList, frameCount: Int(frameCount))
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
        currentStepsElapsed = -1
        gdsp_atomic_store(renderedElapsed, -1)
        syncPaging(masterStep: -1)
        meterState.resetAll()
    }

    func togglePlayback() {
        isPlaying ? stop() : start()
    }

    // MARK: - Pattern Editing

    func setStep(track: String, step: Int, active: Bool) {
        patternView.setStep(track: track, step: step, active: active)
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

    /// Apply a decoded preset the way File > Open does: load it, fall back
    /// to `fallbackName` for files that carry no name, then `finishLoad()`.
    @MainActor
    func openLoaded(_ preset: GroovyPreset, fallbackName: String?, limiterCeiling: Float?) {
        SessionPersistence.applyLoaded(preset, to: self, limiterCeiling: limiterCeiling)
        if patternView.presetName == nil {
            patternView.presetName = fallbackName
        }
        finishLoad()
    }

    /// Housekeeping after a whole-session load (Open, New): drop the roll
    /// and undo histories, bump every track's pattern revision (the editor
    /// keys its algorithm controls on it, so they reload from the loaded
    /// pattern), and republish every streamed setup.
    @MainActor
    func finishLoad() {
        rollHistory.clearAll()
        for track in Const.tracks { rollHistory.bumpPatternRevision(track: track) }
        patternHistory.clear()
        republishAll()
    }

    /// File > New: reset the session to a blank launch (the blank seed of
    /// `preferences`, Startup mode and the default preset ignored). Stops
    /// the transport, loads `GroovyPreset.blank` through the Open path in
    /// one `batch` (one publish, so the callback never plays a mix), then
    /// clears the histories and FX tails. Preferences, `masterVolume` and
    /// the clipboard are kept. UI thread only.
    @MainActor
    func newPattern(preferences: Preferences) {
        if isPlaying { stop() }
        modAssign.cancel()
        patternView.batch {
            SessionPersistence.applyLoaded(.blank(preferences: preferences), to: self,
                                           limiterCeiling: preferences.safetyClipCeiling)
        }
        finishLoad()
        clearFXTails()
        // LFO running state back to LFO()'s, as at a blank launch
        // (`applyLFOs` sets only the persisted fields). The render callback
        // writes these fields; safe here only because the transport is
        // stopped above, so the callback is not running.
        let fresh = LFO()
        for lfo in lfos {
            lfo.phase = fresh.phase
            lfo.sampleHoldValue = fresh.sampleHoldValue
            lfo.lastGridCycles = fresh.lastGridCycles
        }
    }

    // MARK: - FX bypass

    /// Bypass or restore one FX lane, then re-push it so the gate in the
    /// setters below applies. A track re-pushes everything through
    /// `applyTrackFX(index:)` (filter / crush / stutter off or back, the
    /// delay and reverb sends closed or open); the master pushes its UI state
    /// through `setMasterFX`. Writes no `TrackFXUIState`, so un-bypass
    /// restores the settings exactly. A no-op if unchanged; an unknown track
    /// id is ignored. UI thread only.
    func setFXBypassed(_ bypassed: Bool, scope: FXBypassScope) {
        guard patternView.isFXBypassed(scope) != bypassed else { return }
        switch scope {
        case .master:
            patternView.masterFXBypassed = bypassed
            setMasterFX(state: patternView.trackFX(PatternView.masterFXKey).toFXState())
        case .track(let id):
            guard let index = Const.tracks.firstIndex(of: id) else { return }
            if bypassed {
                patternView.fxBypassedTracks.insert(id)
            } else {
                patternView.fxBypassedTracks.remove(id)
            }
            applyTrackFX(index: index)
        }
    }

    /// Clear every FX bypass: all tracks and the master, with every delay
    /// and reverb send reopened. Bypass is never saved, so a pattern load
    /// (`SessionPersistence.applyLoaded`) starts from here. It pushes no FX:
    /// the load's `applyAllTrackFX` does that. UI thread only.
    func clearAllFXBypass() {
        patternView.fxBypassedTracks.removeAll()
        patternView.masterFXBypassed = false
        for d in trackDelays { d.setSendOpen(true) }
        for r in trackReverbs { r.setSendOpen(true) }
    }

    /// Flip one lane's bypass (see `setFXBypassed`).
    func toggleFXBypass(_ scope: FXBypassScope) {
        setFXBypassed(!patternView.isFXBypassed(scope), scope: scope)
    }

    /// The single per-track gate: true while the track at `index` (the
    /// `Const.tracks` order `applyTrackFX` uses) is bypassed. Every track FX
    /// setter consults it, so no push path (FX panel knobs, Mixer pills,
    /// LFO assign auto-enable, BPM resync, loads) can make a bypassed lane
    /// audible.
    func isLaneBypassed(index: Int) -> Bool {
        guard index >= 0 && index < Const.tracks.count else { return false }
        return patternView.isFXBypassed(.track(Const.tracks[index]))
    }

    /// Store a track's filter / crush / stutter state for the audio path.
    /// While the lane is bypassed, the three are stored off with every
    /// setting kept (`FXState.bypassed()`).
    func setTrackFX(index: Int, state input: FXState) {
        guard index < trackFX.count else { return }
        let state = gatedTrackFX(index: index, input)
        trackFX[index].applyControls(from: state)
    }

    /// `input` as the audio path stores it for track `index`: switched off
    /// with every setting kept (`FXState.bypassed()`) while the lane is
    /// bypassed. Shared by `setTrackFX` and the export snapshot.
    func gatedTrackFX(index: Int, _ input: FXState) -> FXState {
        isLaneBypassed(index: index) ? input.bypassed() : input
    }

    /// `input` as the audio path stores it for the master (see
    /// `gatedTrackFX`).
    func gatedMasterFX(_ input: FXState) -> FXState {
        patternView.masterFXBypassed ? input.bypassed() : input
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
        // `setMasterFX` gates it: a load never makes a bypassed master audible.
        setMasterFX(state: patternView.trackFX(PatternView.masterFXKey).toFXState())
    }

    /// Set a track's delay type and params. The type and params always
    /// update; the input send follows the lane's bypass, so a bypassed lane
    /// keeps its delay silent (its tail rings out) whatever the push path.
    func setTrackDelay(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackDelays.count else { return }
        trackDelays[index].configure(type: type, params: params,
                                     sendOpen: !isLaneBypassed(index: index))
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

    /// Internal test accessor: the per-track reverb processors.
    var testReverbProcessors: [ReverbProcessor] { trackReverbs }

    /// Set a track's reverb type and params; the send follows the lane's
    /// bypass, as in `setTrackDelay`.
    func setTrackReverb(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackReverbs.count else { return }
        trackReverbs[index].configure(type: type, params: params,
                                      sendOpen: !isLaneBypassed(index: index))
    }

    /// Store the master's filter / crush / stutter state for the audio
    /// path. While the master is bypassed, the three are stored off with
    /// every setting kept (`FXState.bypassed()`).
    func setMasterFX(state input: FXState) {
        let state = gatedMasterFX(input)
        masterFX.applyControls(from: state)
    }

    func setDynamicsParams(_ params: [String: Double]) {
        // Merge into cache so every key ever set is remembered across rebuilds.
        // UI thread only -- no synchronization needed.
        lastDynamicsParams.merge(params) { _, new in new }
        masterBusChain.updateParams(params)
        Self.applyBypassKeys(params, coldStart: false, to: masterBusChain)
    }

    func setAnalogParams(_ params: [String: Double]) {
        // Merge into cache so every key ever set is remembered across rebuilds.
        // UI thread only -- no synchronization needed.
        lastAnalogParams.merge(params) { _, new in new }
        masterBusChain.updateParams(params)
        Self.applyBypassKeys(params, coldStart: false, to: masterBusChain)
    }

    // MARK: - Master bus persistence

    /// Bumped by every `applyMasterBus`. The master panels hydrate their
    /// knobs from the caches only on appear, so they also re-read on a
    /// change of this, or a panel open during a load would show, and on
    /// the next knob move re-push, the previous pattern's values.
    var masterBusLoadGeneration = 0

    /// The master-bus state to save (`GroovyPreset.masterBus`): the full
    /// effective panel state, so a file does not depend on the defaults of
    /// the build that reads it. `lim_ceiling` only when the user set it.
    func persistedMasterBus() -> MasterBusPreset {
        var dynamics = DynamicsUIState(fromParams: lastDynamicsParams).toParams()
        if lastDynamicsParams["lim_ceiling"] == nil { dynamics["lim_ceiling"] = nil }
        return MasterBusPreset(
            dynamics: dynamics,
            analog: MasterAnalogUIState(fromParams: lastAnalogParams).toParams())
    }

    /// Applies a loaded preset's master bus (nil: a file before 2026-10-28,
    /// loads the default master bus). Replaces both caches, so nothing of
    /// the previous pattern survives the next transport start, and pushes
    /// through the UI setters. Without a saved `lim_ceiling` the limiter
    /// takes `preferenceLimiterCeiling` (the safety-clip preference), as
    /// `rebuildMasterChain` does. UI thread only.
    func applyMasterBus(_ preset: MasterBusPreset?, preferenceLimiterCeiling: Float?) {
        let dyn = MasterBusPreset.sanitised(preset?.dynamics ?? [:],
                                            ranges: MasterBusPreset.dynamicsRanges)
        let ana = MasterBusPreset.sanitised(preset?.analog ?? [:],
                                            ranges: MasterBusPreset.analogRanges)
        // Full state over the defaults, so keys the file lacks reset too.
        var dynamics = DynamicsUIState(fromParams: dyn).toParams()
        let hasCeiling = dyn["lim_ceiling"] != nil
        if !hasCeiling { dynamics["lim_ceiling"] = nil }
        lastDynamicsParams = [:]
        lastAnalogParams = [:]
        setDynamicsParams(dynamics)
        if !hasCeiling {
            // Not cached: the next rebuild seeds it from the preference too.
            masterBusChain.updateParams(["lim_ceiling": Double(preferenceLimiterCeiling ?? -0.3)])
        }
        setAnalogParams(MasterAnalogUIState(fromParams: ana).toParams())
        masterBusLoadGeneration &+= 1
    }

    // MARK: - Bypass routing helper

    /// Applies any `*_bypass` keys in `params` to their owning effects;
    /// effects whose key is absent keep their current state.  When
    /// `coldStart` is true, effects with no cached key get their
    /// `defaultBypassed` state instead (analog stages default bypassed,
    /// dynamics default active -- matching `MasterAnalogUIState` cold state).
    /// Effects that have no `bypassParamKey` (the safety limiter) are never
    /// touched regardless of `coldStart`.
    private static func applyBypassKeys(_ params: [String: Double], coldStart: Bool,
                                        to chain: MasterBusChain) {
        for effect in chain.effects {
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

    /// Rebuild the live master bus with fresh effect instances
    /// (`makeMasterBusChain`), carrying every param previously pushed via
    /// setDynamicsParams / setAnalogParams. The chain object itself is kept
    /// (the callback holds it); only its effects are replaced.
    ///
    /// Called from start() on every transport start.  Also called directly from
    /// tests (hence `internal` rather than `private`) so the rebuild path is
    /// testable without an AVAudioEngine session.
    ///
    /// `preferenceLimiterCeiling`: see `makeMasterBusChain`. Callers on the
    /// main thread should pass `Preferences.shared.safetyClipCeiling`; tests
    /// pass their own isolated value.
    ///
    /// UI thread only.
    func rebuildMasterChain(preferenceLimiterCeiling: Float? = nil) {
        masterBusChain.effects = makeMasterBusChain(
            preferenceLimiterCeiling: preferenceLimiterCeiling).effects
    }

    /// A new master bus chain with fresh effect instances, configured from
    /// the `lastDynamicsParams` / `lastAnalogParams` caches: the chain the
    /// next transport start plays. `rebuildMasterChain` installs its effects
    /// live; export renders through its own (`makeExportSnapshot`).
    ///
    /// `preferenceLimiterCeiling`: when non-nil, used to seed the limiter ceiling
    /// if no `lim_ceiling` key exists in the dynamics cache (i.e. the user has
    /// never touched a dynamics knob).  Nil applies -0.3 dBFS (the factory
    /// default) when no cached value exists.
    ///
    /// UI thread only.
    func makeMasterBusChain(preferenceLimiterCeiling: Float?) -> MasterBusChain {
        let chain = MasterBusChain()
        chain.effects = [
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
            chain.updateParams(dynamicsToApply)
        }

        // Re-apply bypass state from both caches using the cold-start path so
        // that effects with no cached key receive their protocol-defined default
        // (dynamics active, analog stages bypassed -- matching MasterAnalogUIState
        // cold state).  The limiter has no bypassParamKey and is never touched.
        let mergedBypassParams = lastDynamicsParams.merging(lastAnalogParams) { _, new in new }
        Self.applyBypassKeys(mergedBypassParams, coldStart: true, to: chain)

        // Re-apply cached analog params if any have been set.
        if !lastAnalogParams.isEmpty {
            chain.updateParams(lastAnalogParams)
        }
        return chain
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
        let rolled = PatternRandomiser.roll(kind, snapshot, stepCount: patternView.length(for: track),
                                            using: &rng)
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
        // One publish: the callback gets the new sound and pattern together.
        patternView.batch {
            applyTrackSound(track: track, clip.sound)
            patternView.applyTrackPattern(track, clip.pattern)
        }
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

    /// Every history entry records the edited tracks' choke groups, so any
    /// future path that changes a group must record an undo step.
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
        var groups: [String: Int] = [:]
        for track in tracks where patternView.pending.trackIndex(for: track) != nil {
            groups[track] = patternView.chokeGroup(for: track)
        }
        return PatternHistoryEntry(name: name, tracks: patterns, sounds: trackSounds,
                                   chokeGroups: groups)
    }

    /// The current state of what `entry` restores, for the other stack.
    private func inverse(of entry: PatternHistoryEntry) -> PatternHistoryEntry {
        currentEntry(name: entry.name, tracks: Array(entry.tracks.keys),
                     sounds: Array(entry.sounds.keys))
    }

    /// Restore `entry` as one publish: the callback plays the whole undo
    /// or redo from the next step boundary, never its length change alone.
    private func apply(_ entry: PatternHistoryEntry) {
        applyingHistory = true
        defer { applyingHistory = false }
        patternView.batch {
            for (track, state) in entry.tracks {
                patternView.applyTrackPattern(track, state)
                rollHistory.bumpPatternRevision(track: track)
            }
            for (track, sound) in entry.sounds {
                applyTrackSound(track: track, sound)
            }
            for (track, group) in entry.chokeGroups {
                patternView.applyChokeGroup(group, for: track)
            }
        }
    }

    /// The LFO bank as presets persist it (no phase / sample-and-hold
    /// state). Used by `GroovyPreset.from`.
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

    /// Silence every FX tail: per-track and master stutter captures, and
    /// per-track delay and reverb internal state. Filters and the master
    /// bus chain are left alone. Call only while the render callback is not
    /// running (stopped, as New Pattern does): this writes state the
    /// callback reads.
    func clearFXTails() {
        for i in 0..<trackFX.count {
            trackFX[i].stutterCaptureCount = 0
            trackFX[i].stutterPos = 0
            trackFX[i].stutterCaptured = false
        }
        masterFX.stutterCaptureCount = 0
        masterFX.stutterPos = 0
        masterFX.stutterCaptured = false
        for i in 0..<trackDelays.count { trackDelays[i].reset() }
        for i in 0..<trackReverbs.count { trackReverbs[i].reset() }
    }
}

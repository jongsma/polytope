import AVFoundation
import Foundation
import GroovyDSP

@Observable
final class SequencerEngine: @unchecked Sendable {
    /// The audio device (`AVAudioEngineOutput`; tests swap in a
    /// `NullAudioOutput` through `audioOutputForTesting`).
    @ObservationIgnored private var audioOutput: AudioOutput = AVAudioEngineOutput()

    // State the render callback owns and mutates. `@ObservationIgnored`:
    // an observed property's `_modify` would run the observation registrar
    // (a lock) and instantiate a key path (allocates on first use) on the
    // audio thread. No view observes these.
    /// The C++ track-FX chain (FILTER -> CRUSH -> STUTTER per track lane
    /// and the master lane); owns the filter bank. Never reassigned. The
    /// C++ chain is destroyed with its last reference, so it lives exactly
    /// as long as the engine, which outlives the source node (`stop` is
    /// synchronous; the render closure holds the engine weakly), so the
    /// callback never releases it.
    @ObservationIgnored let fxChain = TrackFXChain(sampleRate: Const.sampleRate)
    /// Pre-allocated per-track LFO offset table. The render callback
    /// zeroes it at the top of each block, then enabled LFO bindings add
    /// their offsets into it. See `ModOffsetTable`.
    private let modTable = ModOffsetTable(trackCount: Const.tracks.count)
    /// Per-track mix-modulation ramps, carried across blocks for continuity.
    @ObservationIgnored private var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
    /// UI -> audio hand-off of each track's filter / crush / stutter
    /// controls (one per `Const.tracks`, as the plain C struct), adopted
    /// into the chain's track lanes at the top of `renderBlock`. Writer:
    /// `setTrackFX` (UI thread).
    private let trackFXControls: [TripleBuffer<GDSPFXControls>] =
        (0..<Const.tracks.count).map { _ in TripleBuffer(FXControls.defaults.gdsp) }
    /// The master's controls hand-off, adopted into the chain's master
    /// lane like `trackFXControls`. Writer: `setMasterFX`.
    private let masterFXControls = TripleBuffer(FXControls.defaults.gdsp)
    /// The chain's filter bank (borrowed from `fxChain`).
    var filterBank: FilterBank { fxChain.filterBank }
    /// `setFXReferenceForTesting`: the chain renders the Swift reference
    /// FX, and export snapshots made from this engine do too.
    @ObservationIgnored private(set) var fxReferenceForTesting = false
    /// Never reassigned (`rebuildMasterChain` installs new effects through
    /// its hand-off), so a `let`, not observed: the callback reads it
    /// without the registrar.
    @ObservationIgnored let masterBusChain = MasterBusChain()
    /// Global LFO bank for the modulation system. Four fixed instances;
    /// each carries a `bindings` array that maps it to per-track FX
    /// parameters with configurable depth.
    ///
    /// Observation flows through the `LFO` class itself: user-facing
    /// fields are observed; `phase` / `sampleHoldValue` are
    /// `@ObservationIgnored` so the audio thread can mutate them
    /// without triggering SwiftUI invalidation. The array is a `let`
    /// (never reassigned) and `@ObservationIgnored`: the render callback
    /// reads it without the observation registrar or a key path, and
    /// reads each LFO's config only through its `runtime` hand-off.
    @ObservationIgnored let lfos: [LFO] = (0..<4).map { _ in LFO() }
    /// The four trigger envelopes (ENV 1-4). The callback never reads
    /// them: each write publishes the bank to the C++ envelope bank
    /// (`publishEnvelopes`). A `let`, never reassigned.
    @ObservationIgnored let envelopes: [TriggerEnvelope] = (0..<4).map { _ in TriggerEnvelope() }

    /// Encoded state at the last load or save (`presetComparisonData`),
    /// the reference for `hasUnsavedChanges`. nil until the first mark.
    @ObservationIgnored private(set) var presetBaseline: Data?
    // Scratch buffers for the block pipeline, GDSP_MAX_FRAMES long (what
    // the C++ voice pool renders per call). `sequencerRender` splits a
    // longer callback into chunks of this size.
    /// The track accumulators (one C-stable allocation, `TrackBuffers`).
    @ObservationIgnored let trackBuffers = TrackBuffers(tracks: Const.tracks.count, capacity: Int(GDSP_MAX_FRAMES))
    /// The master buffers: one lane (`left(0)` / `right(0)`) of the same
    /// C-stable kind (FX to C++ item 4, ruling 8).
    @ObservationIgnored let masterBuffers = TrackBuffers(tracks: 1, capacity: Int(GDSP_MAX_FRAMES))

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

    /// The playing pattern and the pattern-local step count of the step
    /// the render callback last played, packed in one word
    /// (`RenderedState`, R3; -1 before the first step and while stopped),
    /// stored by the callback and read by `pollAudioThread` into
    /// `playingPattern`, `currentStepsElapsed` and `currentStep`, so pads
    /// and playheads never tear (plan review 7). Heap-allocated once so the
    /// C atomic has a stable address.
    private let renderedState: UnsafeMutablePointer<GDSPAtomic> = {
        let p = UnsafeMutablePointer<GDSPAtomic>.allocate(capacity: 1)
        p.initialize(to: GDSPAtomic(v: -1))
        return p
    }()

    /// The song position (`SongState`, S9): -1 while no song plays, else
    /// the playing row's index, the steps since it started and the song
    /// end flag, packed in one word. Stored by the callback after every
    /// block, read by `pollAudioThread`. Heap-allocated once (stable
    /// address for the C atomic).
    private let songState: UnsafeMutablePointer<GDSPAtomic> = {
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
    /// Live-recording tap on the final master output (`renderBlock`'s last
    /// call). Lives as long as the engine, so a take outlives stop / start.
    @ObservationIgnored let recordingTap = RecordingTap()

    // Public observable state
    let patternView: PatternView
    var isPlaying = false
    /// The master step the UI highlights (-1 when stopped). Main thread;
    /// derived from `currentStepsElapsed` by the 30 Hz poll
    /// (`pollAudioThread`) with the playing pattern's pending master length.
    var currentStep = -1
    /// Steps since the playing pattern started (pattern-local, R4) of the
    /// step the callback last played (-1 when stopped). Rows derive their
    /// own step from it with `PatternView.trackStep`. Main thread; set by
    /// the poll.
    var currentStepsElapsed = -1
    /// The pattern the callback plays (-1 when stopped). Main thread; set
    /// by the poll, only when it changes.
    var playingPattern = -1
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
        didSet {
            audioOutput.volume = masterVolume
            // The mixer applies master volume after the callback; the take
            // gets it from the recorder's gain instead.
            recordingTap.setGain(masterVolume)
        }
    }

    var isReady = false

    /// The playing song row's index (-1 when no song plays). Main thread;
    /// set by the poll, only when it changes.
    var playingSongRow = -1
    /// Samples since the song start of the step last played (-1 when no
    /// song plays). Main thread; set by the poll, only when it changes.
    var songElapsedSamples = -1
    /// False in SONG mode with no rows: Play (button and Space) is off.
    var canPlay: Bool { !patternView.songMode || !patternView.pending.song.rows.isEmpty }
    /// The sample-and-hold seed of each play, one draw per LFO at
    /// transport start; tests fix it.
    @ObservationIgnored var sampleHoldSeedSource: () -> UInt64 = { UInt64.random(in: 1 ... .max) }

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
        patternView.onPatternSelected = { [weak self] index in
            self?.patternSelected(index)
        }
        patternView.coalescedBaseMode = { [weak self] track in
            // Only a step taken in the selected pattern (selecting breaks
            // coalescing, so this is belt and braces).
            guard let self, let last = self.patternHistory.lastUndo,
                  last.pattern == self.patternView.selectedPattern else { return nil }
            return last.tracks[track]?.mode
        }
        meterUiState.onPoll = { [weak self] in
            self?.pollAudioThread()
        }
        for env in envelopes {
            env.onChange = { [weak self] in self?.publishEnvelopes() }
        }
        publishEnvelopes()
        recordingTap.setGain(masterVolume)
    }

    deinit {
        renderedState.deallocate()
        songState.deallocate()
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
        let multiStem = patternView.pending.multiStemTrackNames
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            publisher.publishAll(tracks: tracks, userParams: params, multiStem: multiStem)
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
        // The track-FX chain's lane constants (lazy statics).
        _ = TrackFXChain.laneCount
        _ = TrackFXChain.masterLane
        // The master chain's and pass 4's constants.
        _ = MasterBusChain.maxStages
        _ = MeterState.masterLeftIndex
        _ = MeterState.masterRightIndex
        // FDN / Diffusion first read these in process() (their inits do
        // not), and a size change (now every block under SIZE modulation)
        // re-reads them there.
        _ = ReverbPrimes.fdnBaseLengths.count
        _ = ReverbPrimes.diffusionCombLengths.count
        _ = ReverbPrimes.diffusionAllpassLengths.count
        // The valve stage's oversampler filter table (computed on first use).
        _ = WaveshaperOversampler2x.taps.count
        // The callback looks up streamed tonal steps' note indices here.
        _ = StreamedEngines.noteIndex.count
        // LFO is @Observable: an observed getter instantiates its key path
        // on first use (about 100 allocations for all of them). The
        // callback reads only the adopted `LFOConfig` now, so this is a
        // backstop for any future observed read on the render path; key
        // paths are cached process-wide, and the Mirror test pins the
        // list to every observed property.
        let lfo = LFO()
        for r in lfoWarmReads { r.read(lfo) }
    }

    /// One read per observed `LFO` property, by name, for
    /// `warmAudioThreadGlobals`. `AudioThreadSafetyTests` compares the
    /// names with the observed properties (Mirror), so a new observed
    /// property cannot be left out.
    static let lfoWarmReads: [(name: String, read: @Sendable (LFO) -> Void)] = [
        ("enabled", { _ = $0.enabled }),
        ("rateHz", { _ = $0.rateHz }),
        ("shape", { _ = $0.shape }),
        ("bindings", { _ = $0.bindings.count }),
        ("rateMode", { _ = $0.rateMode }),
        ("division", { _ = $0.division }),
        ("phaseOffset", { _ = $0.phaseOffset }),
        ("polarity", { _ = $0.polarity }),
    ]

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
        // published while stopped: the selected pattern, with no queue
        // (R13).
        patternView.clearQueue()
        patternView.resetHandoff()
        position.reset(bpm: patternView.pending.bpm, pattern: patternView.pending.selectedPattern,
                       playNowGeneration: patternView.pending.playNowGeneration)
        resetSyncedLFOPhases()
        // A fresh sample-and-hold seed per play (0 means never seeded), so
        // every play draws new levels without the system generator on the
        // audio thread; an export replays this seed from bar 1.
        for lfo in lfos { lfo.reseedSampleHold(sampleHoldSeedSource()) }
        if patternView.songMode && !patternView.pending.song.rows.isEmpty {
            placeSongStart()
        } else {
            position.armForStart() // force immediate step boundary at grid 0
        }
        streaming.reset()
        gdsp_atomic_store(renderedState, -1)
        gdsp_atomic_store(songState, -1)
        rebuildMasterChain(preferenceLimiterCeiling: limiterCeiling)
        // The scratch buffers (trackBuffers, masterBuffers) are allocated at
        // GDSP_MAX_FRAMES in init and never resized.
        // Play starts every FX unit on its set lengths: a knob turned while
        // stopped does not glide in (ruling 14). Adopted at the first block.
        bumpFXSnapEpoch()
        settleFXSends()
    }

    /// Play in SONG mode (after `position.reset`, the synced phase reset
    /// and the S&H reseed of `prepareTransport`): the song starts at the
    /// selected row (`songStartRowID`; row 00 when none or gone) with the
    /// clock at that row's song position `s` in steps, in the order
    /// enterSong, armForStart(atStep:), then, for `s > 0`, the synced LFOs
    /// (`primeSyncedStart`) and the modulation a play from row 00 carries
    /// into the block at `s` (S6): the LFO offsets of a block ending at
    /// `s`, taken on `exportCopy()` copies, give every track's mix ramp
    /// and track filter prime. From row 00 (`s == 0`) the start is the
    /// PATTERN start (`armForStart()`) plus enterSong. Callback stopped
    /// (quiescent); UI thread.
    private func placeSongStart() {
        let slot = patternView.handoff.current
        let song = slot.pointee.song
        let row = max(0, song.index(ofID: slot.pointee.songStartRowID) ?? 0)
        let steps = SongTiming.rowStartSteps(song: song, upTo: row,
                                             masterLength: { slot.pointee.songMasterLength(ofPattern: $0) })
        position.enterSong(slot: slot, atRow: row)
        position.armForStart(atStep: steps)
        guard steps > 0 else { return }

        let grid = Double(steps)
        for lfo in lfos { lfo.primeSyncedStart(gridSteps: grid, seed: lfo.sampleHoldSeed) }

        // The offsets of a block ending at `s`, on copies primed there (a
        // zero-frame tick: synced copies do not move, the real LFOs are
        // untouched).
        let copies = lfos.map { $0.exportCopy() }
        for (copy, lfo) in zip(copies, lfos) {
            copy.primeSyncedStart(gridSteps: grid, seed: lfo.sampleHoldSeed)
        }
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        accumulateLFOs(lfos: copies, table: table, frameCount: 0, bpm: slot.pointee.bpm, gridSteps: grid)
        mixRamps = primedMixRamps(pattern: slot.pointee, table: table, count: mixRamps.count)
        // The filters prime on the current FX controls (adopted here, as
        // the first block would).
        adoptFXControls()
        filterBank.primeTracks(controls: fxChain.trackControls, modulation: table,
                               armed: OfflineRender.envelopeFilterTracks(streaming.lastEnvelopes))
    }

    /// Start every delay and reverb lane fresh on its set lengths (knob
    /// length glide, ruling 14; Play and a session load). UI thread: bumps
    /// each lane's snap epoch, runs `apply` (whose publishes carry the new
    /// epoch), then publishes the epoch on every lane `apply` left
    /// unpublished. One publish per lane either way, so a load never plays
    /// a glided intermediate block.
    func bumpFXSnapEpoch(_ apply: () -> Void = {}) {
        for d in fxChain.delays { d.bumpSnapEpoch() }
        for r in fxChain.reverbs { r.bumpSnapEpoch() }
        apply()
        for d in fxChain.delays { d.publishPendingSnapEpoch() }
        for r in fxChain.reverbs { r.publishPendingSnapEpoch() }
    }

    /// `bumpFXSnapEpoch` for one track's delay and reverb lanes only (ruling
    /// 22: a sound preset load). Other tracks' running glides carry on.
    func bumpFXSnapEpoch(track index: Int, _ apply: () -> Void = {}) {
        let d = fxChain.delays[index], r = fxChain.reverbs[index]
        d.bumpSnapEpoch()
        r.bumpSnapEpoch()
        apply()
        d.publishPendingSnapEpoch()
        r.publishPendingSnapEpoch()
    }

    /// Snap every delay and reverb send onto its target, so a bypass set
    /// while stopped is silent from the first block instead of ramping in.
    /// Only while the callback is not running.
    private func settleFXSends() {
        for d in fxChain.delays { d.settle() }
        for r in fxChain.reverbs { r.settle() }
    }

    /// The live render callback body: one callback of `frameCount` frames
    /// into `bufferList`. Audio thread only (tests call it on their own
    /// render thread).
    /// No lock, allocation, free or dispatch: the pattern comes from the
    /// `PatternHandoff` triple buffer, the position goes out through
    /// `renderedState`.
    func renderBlock(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
        adoptFXControls()
        sequencerRender(
            buffer: bufferList,
            frameCount: frameCount,
            position: &position,
            patterns: patternView.handoff,
            streaming: streaming,
            fxChain: fxChain,
            lfos: lfos,
            modTable: modTable,
            mixRamps: &mixRamps,
            modMonitor: modMonitor,
            masterBusChain: masterBusChain,
            trackBuffers: trackBuffers,
            masterBuffers: masterBuffers,
            meterState: meterState,
            lfoMonitor: lfoMonitor
        )

        gdsp_atomic_store(renderedState, RenderedState.pack(pattern: position.pattern,
                                                            local: position.localElapsed))
        gdsp_atomic_store(songState, position.songActive
                          ? SongState.pack(row: position.songRowIndex, rowSteps: position.rowSteps,
                                           ended: position.songEnded)
                          : -1)
        // The output buffer is now the final master (soft clip and meters
        // done); the tap copies it, never writes it.
        recordingTap.capture(bufferList, frameCount: frameCount)
    }

    /// Adopt the newest published track and master FX controls into the
    /// chain's lanes. Reader side of the hand-offs: the render thread, or
    /// quiescent. The chain copies the plain struct out of the slot, so
    /// nothing is held across the next `acquire()`.
    private func adoptFXControls() {
        for t in 0..<trackFXControls.count {
            let buffer = trackFXControls[t]
            if buffer.acquire() {
                fxChain.adopt(lane: t, buffer.current)
            }
        }
        if masterFXControls.acquire() {
            fxChain.adopt(lane: TrackFXChain.masterLane, masterFXControls.current)
        }
    }

    /// Run by the 30 Hz meter poll (`MeterUiState.onPoll`) while playing:
    /// shows the step the callback last played and lets Follow flip the
    /// page. Edits never wait for it (they publish at once). One source
    /// (`renderedState`), so the playing pattern, the master step and the
    /// elapsed count cannot tear (plan review 7, R3). Follow follows only
    /// while the selected pattern is the playing one (R10). Main thread (a
    /// test's UI thread).
    func pollAudioThread() {
        // The song position (S9); after the song end, Stop (S7).
        let song = SongState.unpack(gdsp_atomic_load(songState))
        if song?.ended == true {
            if let onSongEnd {
                MainActor.assumeIsolated { onSongEnd() }
            } else {
                stop()
            }
            return
        }
        let songRow = song?.row ?? -1
        var elapsed = -1
        if let song {
            let pending = patternView.pending
            let stepSamples = SequencerPosition.stepSamples(bpm: pending.bpm)
            // The callback's row index, clamped to the rows as edited now.
            let row = min(song.row, pending.song.rows.count)
            elapsed = SongTiming.rowStartSamples(song: pending.song, upTo: row, stepSamples: stepSamples,
                                                 masterLength: { pending.songMasterLength(ofPattern: $0) })
                + song.rowSteps * stepSamples
        }
        if songRow != playingSongRow { playingSongRow = songRow }
        if elapsed != songElapsedSamples { songElapsedSamples = elapsed }

        let state = RenderedState.unpack(gdsp_atomic_load(renderedState))
        let playing = state?.pattern ?? -1
        let local = state?.local ?? -1
        let step = state == nil ? -1
            : local % max(1, patternView.pending.masterLength(ofPattern: playing))
        if playing != playingPattern { playingPattern = playing }
        // The queued pattern now plays, or the playing one was queued (R2).
        patternView.clearQueueIfPlaying(playing)
        if local != currentStepsElapsed { currentStepsElapsed = local }
        if step != currentStep { currentStep = step }
        syncPaging(masterStep: playing == patternView.pending.selectedPattern ? step : -1)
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
        if isPlaying { syncPaging(masterStep: followStep) }
    }

    /// The master step Follow tracks: the playing step while the selected
    /// pattern is the playing one, else -1 (R10).
    private var followStep: Int { displayedStep }

    /// True while the grid shows the pattern that plays, so it may draw
    /// the playhead (R10): the pads show what plays, the grid only its own
    /// pattern. False while stopped and before the first step.
    var showsPlayhead: Bool {
        playingPattern >= 0 && playingPattern == patternView.selectedPattern
    }

    /// The master step the grid's playhead marks: `currentStep` while
    /// `showsPlayhead`, else -1.
    var displayedStep: Int { showsPlayhead ? currentStep : -1 }

    /// The pattern-local elapsed steps the grid's rows derive their
    /// playhead from: `currentStepsElapsed` while `showsPlayhead`, else -1.
    var displayedStepsElapsed: Int { showsPlayhead ? currentStepsElapsed : -1 }

    /// Move the grid's keyboard cursor column (R15); flips the page when
    /// it crosses a border, which lets the held steps go (as a page pill
    /// does). Returns the new column. Follow pins the page only while the
    /// grid shows the playing pattern (`showsPlayhead`).
    func moveCursor(column: Int, delta: Int) -> Int {
        var next = paging
        let column = next.moveCursor(column: column, delta: delta,
                                     masterLength: patternView.masterLength,
                                     playing: isPlaying && showsPlayhead)
        if next.page != paging.page { patternView.clearHeldSteps() }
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

    /// The render callback's offset table (LFOs plus the envelopes'
    /// block-rate FX routes after a block). Tests only.
    var modTableForTesting: ModOffsetTable { modTable }
    /// The mix ramps of the last block rendered. Tests only.
    var mixRampsForTesting: [TrackMixRamp] { mixRamps }

    /// The callback's position (song fields included). Render thread only.
    var positionForTesting: SequencerPosition { position }

    /// The song state word the callback last stored (`SongState`; -1
    /// when no song plays). Tests only.
    var songStateForTesting: Int32 { gdsp_atomic_load(songState) }

    /// The pattern the render callback plays now. Render thread only.
    var renderedPatternForTesting: SequencerPattern {
        patternView.handoff.current.pointee
    }

    func start() {
        guard isReady, !isPlaying, canPlay else { return }

        // Read the saved safety-clip ceiling from Preferences (main-thread only
        // access -- start() is always called from the UI thread).  Pass it to
        // rebuildMasterChain so the limiter is seeded correctly before the first
        // dynamics-knob interaction.  safetyClipCeiling is already Float.
        let prefCeiling = MainActor.assumeIsolated {
            Preferences.shared.safetyClipCeiling
        }
        prepareTransport(limiterCeiling: prefCeiling)

        do {
            try audioOutput.start { [weak self] bufferList, frameCount in
                self?.renderBlock(bufferList, frameCount: frameCount)
            }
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
        audioOutput.stop()
        currentStep = -1
        currentStepsElapsed = -1
        playingPattern = -1
        playingSongRow = -1
        songElapsedSamples = -1
        // Stop drops the queue; Play starts the selected pattern.
        patternView.clearQueue()
        gdsp_atomic_store(renderedState, -1)
        gdsp_atomic_store(songState, -1)
        syncPaging(masterStep: -1)
        meterState.resetAll()
    }

#if DEBUG
    /// The audio device seam, for tests: set a `NullAudioOutput` to run
    /// the real `start` / `stop` / `newSession` without a device.
    var audioOutputForTesting: AudioOutput {
        get { audioOutput }
        set { audioOutput = newValue }
    }
#endif

    /// Whether New Session / Init restarts playback after its reset: only
    /// while a take is recording, so the take continues (live recording);
    /// otherwise the reset leaves the transport stopped, as before.
    static func resumesAfterReset(wasPlaying: Bool, recording: Bool) -> Bool {
        wasPlaying && recording
    }

    /// Whether a take is recording, as the main actor sees it
    /// (`LiveRecorder.isRecording`; set by the app). New Session / Init
    /// asks it, not the tap, so a take whose start is still queued counts.
    @ObservationIgnored var isRecordingTake: @MainActor () -> Bool = { false }

    /// The song end (S7), run by the poll: Stop as the Stop button does
    /// (the app routes it through the recorder, so a take ends too, see
    /// `attachRecorder`); nil stops the transport only.
    @ObservationIgnored var onSongEnd: (@MainActor () -> Void)?

    /// Wire the live recorder to this engine (the app at launch): whether
    /// a take records, and the song end stopping the take with the
    /// transport.
    @MainActor
    func attachRecorder(_ recorder: LiveRecorder) {
        isRecordingTake = { [weak recorder] in recorder?.isRecording ?? false }
        onSongEnd = { [weak self, weak recorder] in
            if let recorder { recorder.stopTransport() } else { self?.stop() }
        }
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

    /// Init: clear every pattern (R9). Not an undo step, like New
    /// Session: the history goes with the bank, since its entries belong
    /// to patterns that no longer exist. The envelopes' selected hits in
    /// patterns 2..16 go with those patterns; pattern 1's stay, as Init
    /// kept them before multiple patterns (envelopes are kit).
    func clearAll() {
        patternView.clearAll()
        TriggerEnvelope.batch(envelopes) {
            for env in envelopes where env.selectedHits.contains(where: { $0.pattern != 0 }) {
                env.selectedHits = env.hits(inPattern: 0)
            }
        }
        patternHistory.clear()
    }

    /// Called when synth params change (from knob UI).
    func updateSynthParams(track: String, params: [String: Double]) {
        patternView.params[track] = params
        invalidateSetup(track: track, userParams: params)
    }

    /// Republish `track`'s setup after a drift or multi-stem mode change.
    private func republishSetup(track: String) {
        invalidateSetup(track: track, userParams: patternView.params[track] ?? [:])
    }

    /// Recalibrate and republish `track`'s setup (on the publisher's
    /// queue) with what every pattern needs (R6): the drifted stem-B params
    /// when any pattern has stems for it, and the notes it plays in any
    /// pattern first.
    private func invalidateSetup(track: String, userParams: [String: Double]) {
        let pattern = patternView.pending
        guard let idx = pattern.trackIndex(for: track), let publisher = setupPublisher else { return }
        publisher.invalidate(track: pattern.tracks[idx], userParams: userParams,
                             multiStem: pattern.anyPatternMultiStem(track: idx),
                             playingNotes: StreamedSetupPublisher.playingNotes(pattern.trackRhythms(track: idx)))
    }

    /// Recalibrate and republish every track's streamed setup after
    /// loading a preset.
    func republishAll() {
        setupPublisher?.publishAll(tracks: patternView.pending.tracks, userParams: patternView.params,
                                   multiStem: patternView.pending.multiStemTrackNames)
    }

    /// Apply a decoded preset the way File > Open does: load it, fall back
    /// to `fallbackName` for files that carry no name, then `finishLoad()`.
    /// The load runs in one `batch`, so a playing callback never adopts a
    /// half-loaded pattern.
    @MainActor
    func openLoaded(_ preset: GroovyPreset, fallbackName: String?, limiterCeiling: Float?) {
        patternView.batch {
            SessionPersistence.applyLoaded(preset, to: self, limiterCeiling: limiterCeiling)
        }
        if patternView.presetName == nil {
            patternView.presetName = fallbackName
        }
        finishLoad()
    }

    /// Housekeeping after a whole-session load (Open, New): drop the roll
    /// and undo histories, bump every track's pattern revision (the editor
    /// keys its algorithm controls on it, so they reload from the loaded
    /// pattern), republish every streamed setup, and take the loaded state
    /// as the unsaved-changes baseline.
    @MainActor
    func finishLoad() {
        rollHistory.clearAll()
        for track in Const.tracks { rollHistory.bumpPatternRevision(track: track) }
        patternHistory.clear()
        republishAll()
        markPresetBaseline()
    }

    // MARK: - Unsaved changes

    /// The session as a `.groovy` file would hold it, with `name`,
    /// `artist` (a Save that renames is not a change) and the selected
    /// pattern (selecting a pad is not a change, R16) left out. Encoded
    /// with sorted keys, so equal states give equal bytes. nil if encoding
    /// fails.
    @MainActor
    func presetComparisonData() -> Data? {
        var preset = GroovyPreset.from(patternView: patternView, engine: self)
        preset.name = nil
        preset.artist = nil
        preset.selectedPattern = nil
        preset.songMode = nil
        return try? preset.encode()
    }

    /// Take the current state as the "unchanged" reference. Called after
    /// every load (`finishLoad`) and every successful save.
    @MainActor
    func markPresetBaseline() {
        presetBaseline = presetComparisonData()
    }

    /// True when the session differs from the state last loaded or saved,
    /// or when there is no baseline (a restored session that was never
    /// saved).
    @MainActor
    var hasUnsavedChanges: Bool {
        guard let baseline = presetBaseline else { return true }
        return presetComparisonData() != baseline
    }

    /// File > New Session: reset the session to a blank launch (the blank seed of
    /// `preferences`, Startup mode and the default preset ignored). Stops
    /// the transport, loads `GroovyPreset.blank` through the Open path in
    /// one `batch` (one publish, so the callback never plays a mix), then
    /// clears the histories and FX tails. Preferences, `masterVolume` and
    /// the clipboard are kept. UI thread only.
    @MainActor
    func newSession(preferences: Preferences) {
        let resume = Self.resumesAfterReset(wasPlaying: isPlaying, recording: isRecordingTake())
        if isPlaying { stop() }
        modAssign.cancel()
        patternView.batch {
            // All 16 patterns cleared, pattern 1 selected (R9): the blank
            // load below writes pattern 1.
            patternView.resetPatternBank()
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
            lfo.sampleHoldRng = fresh.sampleHoldRng
            lfo.appliedSampleHoldSeed = fresh.appliedSampleHoldSeed
            lfo.reseedSampleHold(0)
        }
        // While recording, playback resumes so the take continues.
        if resume { start() }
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
            setMasterFX(controls: patternView.trackFX(PatternView.masterFXKey).fxControls)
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
        for d in fxChain.delays { d.setSendOpen(true) }
        for r in fxChain.reverbs { r.setSendOpen(true) }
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

    /// Store a track's filter / crush / stutter controls for the audio
    /// path. While the lane is bypassed, the three are stored off with
    /// every setting kept (`FXControls.bypassed()`).
    func setTrackFX(index: Int, controls input: FXControls) {
        guard index >= 0 && index < trackFXControls.count else { return }
        trackFXControls[index].publish(gatedTrackFX(index: index, input).gdsp)
    }

    /// `setTrackFX(index:controls:)` with `input.controls`.
    func setTrackFX(index: Int, state input: FXState) {
        setTrackFX(index: index, controls: input.controls)
    }

    /// `input` as the audio path stores it for track `index`: switched off
    /// with every setting kept (`FXControls.bypassed()`) while the lane is
    /// bypassed. Shared by `setTrackFX` and the export snapshot.
    func gatedTrackFX(index: Int, _ input: FXControls) -> FXControls {
        isLaneBypassed(index: index) ? input.bypassed() : input
    }

    /// `input` as the audio path stores it for the master (see
    /// `gatedTrackFX`).
    func gatedMasterFX(_ input: FXControls) -> FXControls {
        patternView.masterFXBypassed ? input.bypassed() : input
    }

    /// Push one track's UI FX state (filter / crusher / stutter, delay,
    /// reverb) to the audio engine. FXPanel only pushes for the track it
    /// shows; preset loads, session restore and sound presets change FX
    /// for tracks that may not be on screen, so they call this instead.
    func applyTrackFX(index: Int) {
        guard index >= 0 && index < Const.tracks.count else { return }
        let ui = patternView.trackFX(Const.tracks[index])
        setTrackFX(index: index, controls: ui.fxControls)
        setTrackDelay(index: index, type: Int(ui.delayType), params: ui.delayParams(bpm: patternView.bpm))
        setTrackReverb(index: index, type: Int(ui.reverbType), params: ui.reverbParams)
    }

    /// Push every track's UI FX state to the audio engine. Call after any
    /// preset load, once BPM is set (BPM-synced delays read it).
    func applyAllTrackFX() {
        // A load starts every FX unit on the loaded lengths (ruling 14).
        bumpFXSnapEpoch {
            for index in Const.tracks.indices {
                applyTrackFX(index: index)
            }
        }
        // `setMasterFX` gates it: a load never makes a bypassed master audible.
        setMasterFX(controls: patternView.trackFX(PatternView.masterFXKey).fxControls)
    }

    /// Set a track's delay type and params. The type and params always
    /// update; the input send follows the lane's bypass, so a bypassed lane
    /// keeps its delay silent (its tail rings out) whatever the push path.
    func setTrackDelay(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < fxChain.delays.count else { return }
        fxChain.delays[index].configure(type: type, params: params,
                                     sendOpen: !isLaneBypassed(index: index))
    }

    /// Internal test accessor: the per-track delays (the C++ lanes'
    /// `TrackDelay`s), so unit tests can drive them directly without going
    /// through the audio engine. Only accessible via `@testable import`.
    var testDelayProcessors: [TrackDelay] { fxChain.delays }

    /// Internal test accessor: track `t`'s post-FX buffer of the last block
    /// (what an export stem records before its soft clip). Render thread.
    func testTrackBuffer(_ t: Int, frames: Int) -> (l: [Float], r: [Float]) {
        trackBuffers.copy(track: t, frames: frames)
    }

    /// Internal test accessor: the per-track FX state the audio path
    /// reads, with each hand-off's latest published controls applied (the
    /// UI's view: what the next block plays). UI thread. Only accessible
    /// via `@testable import`.
    var testTrackFXStates: [FXState] {
        trackFXControls.map { buffer in
            var s = FXState()
            s.applyControls(FXControls(buffer.latest))
            return s
        }
    }

    /// Internal test accessor: each track lane as the render callback sees
    /// it (adopted controls, crush and stutter positions; `fxChain.probe`),
    /// as plain values. Read only while no render runs.
    var testTrackFXStatesAudio: [FXAudioSnapshot] {
        trackFXControls.indices.map { fxChain.probe(lane: $0) }
    }

    /// Internal test accessor: the latest published FX controls per track
    /// and for the master (the writer's view). UI thread.
    var testFXControlsLatest: (tracks: [FXControls], master: FXControls) {
        (trackFXControls.map { FXControls($0.latest) }, FXControls(masterFXControls.latest))
    }

    /// Internal test accessor: the master lane as the render callback sees it
    /// (see `testTrackFXStatesAudio`).
    var testMasterFXStateAudio: FXAudioSnapshot { fxChain.probe(lane: TrackFXChain.masterLane) }

    /// Internal test accessor: the master FX state the audio path reads,
    /// with the latest published controls applied (see `testTrackFXStates`).
    var testMasterFXState: FXState {
        var s = FXState()
        s.applyControls(FXControls(masterFXControls.latest))
        return s
    }

    /// Tests only, quiescent (no render running): with `on`, the chain
    /// renders the Swift reference FX (`TrackFXChain.referenceMode`) and
    /// the master chain all of pass 4 in Swift (`MasterBusChain.referenceMode`,
    /// FX to C++ item 4, ruling 20), its
    /// Swift delays and reverbs built from each lane's latest delay and
    /// reverb publish and send (later configures go to both sides; nothing
    /// is re-pushed), and export snapshots made from
    /// this engine copy the flag. Call it before the first render: before
    /// or after `applyAllTrackFX` / `prepareTransport` (a send the C++ gate
    /// has already settled is settled on the reference too), never once a
    /// render has moved the delay lines, stutter or a ramping gate, which
    /// the fresh reference does not copy.
    func setFXReferenceForTesting(_ on: Bool) {
        fxReferenceForTesting = on
        fxChain.referenceMode = on
        masterBusChain.referenceMode = on
    }

    /// Internal test accessor: the per-track reverbs (the C++ lanes'
    /// `TrackReverb`s), as `testDelayProcessors`.
    var testReverbProcessors: [TrackReverb] { fxChain.reverbs }

    /// Set a track's reverb type and params; the send follows the lane's
    /// bypass, as in `setTrackDelay`.
    func setTrackReverb(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < fxChain.reverbs.count else { return }
        fxChain.reverbs[index].configure(type: type, params: params,
                                         sendOpen: !isLaneBypassed(index: index))
    }

    /// Store the master's filter / crush / stutter controls for the audio
    /// path. While the master is bypassed, the three are stored off with
    /// every setting kept (`FXControls.bypassed()`).
    func setMasterFX(controls input: FXControls) {
        masterFXControls.publish(gatedMasterFX(input).gdsp)
    }

    /// `setMasterFX(controls:)` with `input.controls`.
    func setMasterFX(state input: FXState) {
        setMasterFX(controls: input.controls)
    }

    func setDynamicsParams(_ params: [String: Double]) {
        // Merge into cache so every key ever set is remembered across rebuilds.
        // UI thread only -- no synchronization needed.
        lastDynamicsParams.merge(params) { _, new in new }
        masterBusChain.edit { c in
            c.mergeParams(params)
            Self.applyBypassKeys(params, coldStart: false, to: &c)
        }
    }

    func setAnalogParams(_ params: [String: Double]) {
        // Merge into cache so every key ever set is remembered across rebuilds.
        // UI thread only -- no synchronization needed.
        lastAnalogParams.merge(params) { _, new in new }
        masterBusChain.edit { c in
            c.mergeParams(params)
            Self.applyBypassKeys(params, coldStart: false, to: &c)
        }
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
                                        to chain: inout MasterBusChain.Config) {
        for (i, effect) in chain.effects.enumerated() {
            guard let key = effect.bypassParamKey else { continue }
            // Un-bypass false-edge (bypassed -> active): the stage resets when
            // the audio thread adopts it (`resetOnEnable`), so it resumes from
            // silence rather than frozen envelope/filter/flux state -- no tail
            // from a previous loud passage bleeding through on re-enable
            // (TODO 65). Reset ONLY on the transition, never on a plain param
            // update or a stays-active push. coldStart skips it: a freshly
            // built chain already starts from zeroed state.
            if let v = params[key] {
                chain.setBypass(v > 0.5, at: i, resetOnEnable: !coldStart)
            } else if coldStart {
                chain.setBypass(effect.defaultBypassed, at: i, resetOnEnable: false)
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
        masterBusChain.install(from: makeMasterBusChain(
            preferenceLimiterCeiling: preferenceLimiterCeiling))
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
        // Re-apply bypass state from both caches using the cold-start path so
        // that effects with no cached key receive their protocol-defined default
        // (dynamics active, analog stages bypassed -- matching MasterAnalogUIState
        // cold state).  The limiter has no bypassParamKey and is never touched.
        let mergedBypassParams = lastDynamicsParams.merging(lastAnalogParams) { _, new in new }
        // One publish, in today's order: dynamics params, cold-start bypass,
        // analog params (the analog keys win on overlap).
        chain.edit { c in
            if !dynamicsToApply.isEmpty { c.mergeParams(dynamicsToApply) }
            Self.applyBypassKeys(mergedBypassParams, coldStart: true, to: &c)
            if !lastAnalogParams.isEmpty { c.mergeParams(lastAnalogParams) }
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
        invalidateSetup(track: track, userParams: patternView.params[track] ?? [:])
    }

    /// Resolve every `.synth` binding's `synthSlot` (and the `synthEngine`
    /// it indexes, ruling J) from its `param` and the bound track's current
    /// engine (`StreamedEngines.slotKeys`); -1
    /// when the engine is not streamed or lacks the key, which keeps the
    /// binding but makes it inactive. Main thread only: each LFO's
    /// `bindings` array is rebuilt and assigned once (one config publish
    /// the audio thread adopts on its next block), and only when a slot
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
        for env in envelopes {
            var bindings = env.bindings
            var changed = false
            for i in bindings.indices where bindings[i].target.kind == .synth {
                if StreamedEngines.resolve(&bindings[i].target, in: patternView.pending) {
                    changed = true
                }
            }
            if changed { env.bindings = bindings }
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
        // A loaded sound starts its FX on the set lengths (ruling 22).
        bumpFXSnapEpoch(track: idx) { applyTrackFX(index: idx) }
        resolveSynthSlots()
        invalidateSetup(track: track, userParams: patternView.params[track] ?? [:])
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

    /// Roll the pattern of `track` in the selected pattern within its
    /// current rhythm mode; the length never changes. Back history is per
    /// pattern (R11).
    func rollPattern(track: String, kind: RollKind) {
        var rng = SystemRandomNumberGenerator()
        rollPattern(track: track, kind: kind, using: &rng)
    }

    func rollPattern<R: RandomNumberGenerator>(track: String, kind: RollKind, using rng: inout R) {
        guard let snapshot = patternView.patternSnapshot(track: track) else { return }
        let rolled = PatternRandomiser.roll(kind, snapshot, stepCount: patternView.length(for: track),
                                            using: &rng)
        rollHistory.pushPattern(snapshot, track: track, pattern: patternView.selectedPattern)
        patternView.restorePattern(track: track, rolled,
                                   editName: kind == .mutate ? "Mutate" : "Randomise")
    }

    /// Restore `track`'s rhythm in the selected pattern from before that
    /// pattern's last roll. Snapshots equal to
    /// the current pattern (a roll since undone with Cmd+Z) are skipped;
    /// if only those remain, nothing changes.
    func stepBackPattern(track: String) {
        guard let current = patternView.patternSnapshot(track: track) else { return }
        let index = patternView.selectedPattern
        while let snapshot = rollHistory.popPattern(track: track, pattern: index) {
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
                                 sounds: e.includesSound ? e.tracks : [], song: e.includesSong)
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

    /// Undo the newest step wherever it was made: its pattern is selected
    /// first (so the change is visible and the inverse reads that
    /// pattern), then restored. One publish.
    func undo() {
        guard let entry = patternHistory.popUndo() else { return }
        patternView.batch {
            selectPattern(of: entry)
            patternHistory.pushRedo(inverse(of: entry))
            apply(entry)
        }
    }

    func redo() {
        guard let entry = patternHistory.popRedo() else { return }
        patternView.batch {
            selectPattern(of: entry)
            patternHistory.pushUndoKeepingRedo(inverse(of: entry))
            apply(entry)
        }
    }

    /// Select the pattern `entry` belongs to, if any (R12).
    private func selectPattern(of entry: PatternHistoryEntry) {
        guard let p = entry.pattern else { return }
        patternView.selectPattern(p)
    }

    var canPaste: Bool { clipboard != nil }

    // MARK: - Patterns: pad clicks, whole-pattern copy / paste / clear

    /// What a plain pad click does while playing ("Pattern pad click").
    /// `applyPreferences` wires it to the preference; tests inject it.
    @ObservationIgnored var padClickMode: () -> PatternPadClick = { .selectAndQueue }

    /// Whether track paste carries the sound ("Track paste").
    /// `applyPreferences` wires it to the preference; tests inject it.
    @ObservationIgnored var trackPasteMode: () -> TrackPasteMode = { .rhythmAndSound }

    /// The last copied whole pattern, for Paste Pattern.
    var patternClipboard: PatternClipboard?

    /// True when Paste Pattern has something to paste.
    var canPastePattern: Bool { patternClipboard != nil }

    /// Select the pattern `delta` pads away, wrapping 16 -> 1 and 1 -> 16
    /// (Edit > Previous / Next Pattern, Cmd+[ / Cmd+]). Selects only, also
    /// while playing.
    func selectAdjacentPattern(_ delta: Int) {
        patternView.selectPattern(KeyboardNavigation.wrappedIndex(
            current: patternView.selectedPattern, delta: delta, count: Const.patternCount))
    }

    /// True when Queue Selected Pattern (Cmd+Return) can act: only while
    /// playing, and never in SONG mode (the song picks the patterns).
    var canQueueSelectedPattern: Bool { isPlaying && !patternView.songMode }

    /// Queue the selected pattern to start at the playing pattern's end
    /// (Edit > Queue Selected Pattern). No-op while stopped or in SONG.
    func queueSelectedPattern() {
        guard canQueueSelectedPattern else { return }
        patternView.queuePattern(patternView.selectedPattern)
    }

    /// A click on pattern pad `i`. While playing, "Select and queue" (the
    /// default) selects and queues on a plain click and only selects with
    /// Option; "Select only" swaps them. While stopped it only selects
    /// (Play starts the selected pattern), and in SONG mode it only
    /// selects whatever the preference (the song picks the patterns). One
    /// publish.
    func padClick(_ i: Int, option: Bool) {
        guard isPlaying, !patternView.songMode else {
            patternView.selectPattern(i)
            return
        }
        let queues = (padClickMode() == .selectAndQueue) != option
        patternView.batch {
            patternView.selectPattern(i)
            if queues { patternView.queuePattern(i) }
        }
    }

    /// After the selection moved to `index` (`PatternView.onPatternSelected`):
    /// the editor's algorithm controls reload from the new working copy,
    /// and the next edit starts a new undo step (R12).
    private func patternSelected(_ index: Int) {
        patternHistory.breakCoalescing()
        for track in Const.tracks { rollHistory.bumpPatternRevision(track: track) }
    }

    /// Pattern `i`'s rhythm and the envelopes' selected hits in it, hits
    /// stored in pattern 0 (what copy takes, and what Task 5's
    /// whole-pattern undo saves before a paste or clear).
    func patternContents(_ i: Int) -> PatternClipboard {
        PatternClipboard(rhythm: patternView.patternRhythm(i),
                         envelopeHits: envelopes.map { env in
                             Set(env.hits(inPattern: i).map { $0.inPattern(0) })
                         })
    }

    /// Make pattern `i` hold `contents`: its rhythm (one pattern publish)
    /// and each envelope's selected hits in it (one envelope publish);
    /// other patterns' hits stay. Paste, clear and their undo apply
    /// through this; records no undo step. Contents whose rhythm does not
    /// fit (row count) are refused whole, hits included. Returns whether
    /// it applied.
    @discardableResult
    func applyPatternContents(_ contents: PatternClipboard, to i: Int) -> Bool {
        guard fits(contents, at: i) else { return false }
        patternView.setPatternRhythm(contents.rhythm, at: i)
        TriggerEnvelope.batch(envelopes) {
            for (e, env) in envelopes.enumerated() {
                env.replaceHits(inPattern: i, with: e < contents.envelopeHits.count ? contents.envelopeHits[e] : [])
            }
        }
        if i == patternView.selectedPattern {
            for track in Const.tracks { rollHistory.bumpPatternRevision(track: track) }
        }
        return true
    }

    /// True when `contents` can replace pattern `i`.
    private func fits(_ contents: PatternClipboard, at i: Int) -> Bool {
        i >= 0 && i < Const.patternCount
            && contents.rhythm.tracks.count == patternView.pending.tracks.count
    }

    /// Replace pattern `i` with `contents` as one undo step named `name`
    /// (whole-pattern paste and clear). Records nothing when the contents
    /// do not fit or change nothing.
    private func replacePattern(_ i: Int, with contents: PatternClipboard, name: String) {
        guard fits(contents, at: i) else { return }
        let before = patternContents(i)
        guard before != contents else { return }
        lastRecorded = nil
        patternHistory.push(PatternHistoryEntry(name: name, tracks: [:], sounds: [:], pattern: i,
                                                wholePattern: WholePatternState(index: i, contents: before)),
                            key: nil, now: Date())
        applyPatternContents(contents, to: i)
    }

    /// Copy pattern `i` (rhythm and envelope hits) to `patternClipboard`.
    func copyPattern(_ i: Int) {
        guard i >= 0, i < Const.patternCount else { return }
        patternClipboard = patternContents(i)
    }

    /// Replace pattern `i` with `patternClipboard`. No-op without one.
    func pastePattern(into i: Int) {
        guard let clip = patternClipboard else { return }
        replacePattern(i, with: clip, name: "Paste Pattern")
    }

    /// Clear pattern `i`: every track cleared as Clear Track clears one
    /// (empty Manual rows at the default length, keep running) and the
    /// envelope hits in it removed.
    func clearWholePattern(_ i: Int) {
        let empty = PatternClipboard(rhythm: .empty(trackLength: patternView.defaultTrackLength),
                                     envelopeHits: envelopes.map { _ in [] })
        replacePattern(i, with: empty, name: "Clear Pattern")
    }

    /// Copy `track`'s pattern and sound (a value copy).
    func copyTrack(_ track: String) {
        guard let pattern = patternView.trackPattern(track) else { return }
        clipboard = TrackClipboard(
            pattern: pattern,
            sound: TrackSound(engineName: patternView.engineName(for: track),
                              params: patternView.params[track] ?? [:]))
    }

    /// Replace `track`'s rhythm in the selected pattern with the
    /// clipboard's, and with "Track paste" = "Rhythm and sound" (the
    /// default) its sound in the kit too, as one undo step. Mix, FX, name
    /// and colour stay.
    func pasteTrack(_ track: String) {
        let withSound = trackPasteMode() == .rhythmAndSound
        guard let clip = clipboard,
              patternView.pending.trackIndex(for: track) != nil,
              !withSound || SynthEngines.named(clip.sound.engineName) != nil else { return }
        recordEdit(PatternEdit(name: "Paste Track", tracks: [track],
                               coalesceKey: nil, includesSound: withSound))
        let was = applyingHistory
        applyingHistory = true
        // One publish: the callback gets the new sound and pattern together.
        patternView.batch {
            if withSound { applyTrackSound(track: track, clip.sound) }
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

    /// Every history entry records the edited tracks' choke groups and
    /// MONO switches, so any future path that changes one must record an
    /// undo step. `song` saves the whole song (song edits), so an entry
    /// equals its inverse exactly when the song did not change.
    private func currentEntry(name: String, tracks: [String], sounds: [String],
                              song: Bool = false) -> PatternHistoryEntry {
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
        var monos: [String: Bool] = [:]
        for track in tracks where patternView.pending.trackIndex(for: track) != nil {
            groups[track] = patternView.chokeGroup(for: track)
            monos[track] = patternView.isMono(track)
        }
        return PatternHistoryEntry(name: name, tracks: patterns, sounds: trackSounds,
                                   chokeGroups: groups, monos: monos,
                                   pattern: patterns.isEmpty ? nil : patternView.selectedPattern,
                                   song: song ? patternView.pending.song : nil)
    }

    /// The current state of what `entry` restores, for the other stack.
    /// Undo / redo select the entry's pattern before calling this, so the
    /// inverse reads (and records) the same pattern.
    private func inverse(of entry: PatternHistoryEntry) -> PatternHistoryEntry {
        if let whole = entry.wholePattern {
            return PatternHistoryEntry(name: entry.name, tracks: [:], sounds: [:], pattern: whole.index,
                                       wholePattern: WholePatternState(index: whole.index,
                                                                       contents: patternContents(whole.index)))
        }
        return currentEntry(name: entry.name, tracks: Array(entry.tracks.keys),
                            sounds: Array(entry.sounds.keys), song: entry.song != nil)
    }

    /// Restore `entry` as one publish: the callback plays the whole undo
    /// or redo from the next step boundary, never its length change alone.
    private func apply(_ entry: PatternHistoryEntry) {
        applyingHistory = true
        defer { applyingHistory = false }
        patternView.batch {
            // Whole-pattern step: its rhythm and envelope hits (republishes
            // the envelopes, tells drift about stem changes).
            if let whole = entry.wholePattern {
                applyPatternContents(whole.contents, to: whole.index)
            }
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
            for (track, on) in entry.monos {
                patternView.applyMono(on, for: track)
            }
            // A song step: the song with its ids; the selection stays valid.
            if let song = entry.song {
                patternView.restoreSong(song)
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

    /// The envelope bank as presets persist it. Used by `GroovyPreset.from`.
    func persistedEnvelopeConfigs() -> [EnvelopePersistedConfig] {
        envelopes.map(\.persisted)
    }

    /// Publish all four envelopes to the C++ envelope bank. Called by every
    /// envelope write (once per `TriggerEnvelope.batch`). UI thread.
    func publishEnvelopes() {
        streaming.publishEnvelopes(envelopes.map { $0.gdspConfig() })
        // The hit-picking overlay belongs to an envelope on selected hits;
        // any path that moves it off them ends picking (plan review 5).
        if let p = modAssign.pickingHits,
           !envelopes.indices.contains(p) || envelopes[p].source != .selectedHits {
            modAssign.endHitPicking()
        }
    }

    /// Set envelope `envelope`'s TRIGGER source (the TRIGGER menu). Ending
    /// the overlay is left to `publishEnvelopes`. UI thread.
    func setTriggerSource(envelope: Int, _ source: EnvelopeTriggerSource) {
        guard envelopes.indices.contains(envelope) else { return }
        envelopes[envelope].source = source
    }

    /// Toggle `(track, step)` in envelope `envelope`'s hit selection
    /// (ruling 18, plan review 4). Adding needs a hit within the track's
    /// length; removing a stored selection always works (even with no hit
    /// there now, or past a shortened length). Not a pattern undo step;
    /// the session counts as edited, as for any envelope edit. Returns
    /// whether the selection changed; a refused add bumps
    /// `modAssign.refusedHitClicks` for the banner's cue. UI thread.
    @discardableResult
    func toggleSelectedHit(envelope: Int, track: Int, step: Int) -> Bool {
        guard envelopes.indices.contains(envelope) else { return false }
        let env = envelopes[envelope]
        // New hits belong to the selected pattern (R5).
        let hit = EnvelopeHit(pattern: patternView.pending.selectedPattern, track: track, step: step)
        if env.selectedHits.contains(hit) {
            env.selectedHits.remove(hit)
            return true
        }
        guard TriggerEnvelope.isPlayable(hit, in: patternView.pending) else {
            // Refused: the banner gives a short cue instead of nothing.
            modAssign.noteRefusedHit()
            return false
        }
        env.selectedHits.insert(hit)
        return true
    }

    /// Silence every FX tail: per-track and master stutter captures, and
    /// per-track delay and reverb internal state. Filters and the master
    /// bus chain are left alone. Call only while the render callback is not
    /// running (stopped, as New Session does): this writes state the
    /// callback reads.
    func clearFXTails() {
        // Also resets every delay and reverb (`TrackDelay.reset`,
        // `TrackReverb.reset`).
        fxChain.clearTails()
    }
}

// MARK: - Modulation sources (LFOs and trigger envelopes)

extension SequencerEngine {
    /// True when `source` names an existing LFO or envelope.
    func hasSource(_ source: ModSource) -> Bool {
        switch source {
        case .lfo(let i): return lfos.indices.contains(i)
        case .env(let i): return envelopes.indices.contains(i)
        }
    }

    /// The bindings of an LFO or envelope (empty for a bad index).
    func bindings(of source: ModSource) -> [LFOBinding] {
        guard hasSource(source) else { return [] }
        switch source {
        case .lfo(let i): return lfos[i].bindings
        case .env(let i): return envelopes[i].bindings
        }
    }

    /// Replace the bindings of an LFO or envelope (one publish).
    func setBindings(_ bindings: [LFOBinding], of source: ModSource) {
        guard hasSource(source) else { return }
        switch source {
        case .lfo(let i): lfos[i].bindings = bindings
        case .env(let i): envelopes[i].bindings = bindings
        }
    }

    /// The binding cap of a source (4 for both kinds).
    func maxBindings(of source: ModSource) -> Int {
        switch source {
        case .lfo: return LFO.maxBindings
        case .env: return TriggerEnvelope.maxBindings
        }
    }

    /// Run `body` with LFO and envelope publishing deferred: one publish
    /// per bank after it (`LFO.batch` + `TriggerEnvelope.batch`).
    func modBatch(_ body: () -> Void) {
        LFO.batch(lfos) {
            TriggerEnvelope.batch(envelopes, body)
        }
    }

    /// The grid's trigger-tag column: every row's tag, one per track
    /// (0.9.1 addendum, goal 7).
    func envelopeTagColumn() -> EnvelopeTagColumn {
        EnvelopeTagColumn(tags: Const.tracks.indices.map { envelopeTriggerTag(trackIndex: $0) })
    }

    /// The row-header trigger tag of `trackIndex` (nil when no envelope
    /// fires on that track or on custom hits of it). Targets read
    /// "<track display name> <knob>": a Sound knob by its full param
    /// title, an FX knob by `ModTarget.qualifiedName` (plan ruling 19).
    func envelopeTriggerTag(trackIndex: Int) -> EnvelopeTriggerTag? {
        let pattern = patternView.pending
        return EnvelopeTriggerTag.make(trackIndex: trackIndex, envelopes: envelopes,
                                       pattern: pattern.selectedPattern,
                                       isPlayable: { TriggerEnvelope.isPlayable($0, in: pattern) }) { target, _ in
            let i = max(0, min(Const.tracks.count - 1, target.trackIndex))
            let track = patternView.displayName(for: Const.tracks[i])
            let knob: String
            if target.kind == .synth {
                knob = target.param.map(StreamedEngines.fullTitle(for:)) ?? "Sound"
            } else {
                knob = target.kind.qualifiedName
            }
            return "\(track) \(knob)"
        }
    }
}

/// Live recording starts and stops the engine's transport.
extension SequencerEngine: RecordingTransport {}

/// The callback's report to the poll (R3): the playing pattern and its
/// pattern-local step count in one atomic word, `(pattern << 26) | local`,
/// -1 before the first step and while stopped. `local` wraps at 2^26
/// steps (over a month at 300 BPM). Allocation-free (audio thread).
enum RenderedState {
    // Literals, not computed statics: no lazy initialiser runs on the
    // audio thread's first block (-Onone builds).
    static let localBits = 26
    static let localMask = 0x3FF_FFFF

    /// The packed word; -1 when `local < 0` (no step played yet).
    static func pack(pattern: Int, local: Int) -> Int32 {
        guard local >= 0 else { return -1 }
        let p = min(max(pattern, 0), Const.patternCount - 1)
        return Int32(truncatingIfNeeded: (p << localBits) | (local & localMask))
    }

    /// The pattern and local count of `v`, or nil for a negative word.
    static func unpack(_ v: Int32) -> (pattern: Int, local: Int)? {
        guard v >= 0 else { return nil }
        let w = Int(v)
        return (w >> localBits, w & localMask)
    }
}

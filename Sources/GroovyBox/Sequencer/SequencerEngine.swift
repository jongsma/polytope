import AVFoundation
import Foundation

@Observable
final class SequencerEngine: @unchecked Sendable {
    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?

    // Double-buffered pattern state
    private var activePattern = SequencerPattern()
    private var _needsSwap = false

    // Voice pool for sample playback
    private var voicePool = VoicePool()
    private var trackFX: [FXState] = (0..<Const.tracks.count).map { _ in FXState() }
    /// Pre-allocated per-track modulation accumulator. Reset to zero at
    /// the top of each block, then bindings from enabled LFOs add their
    /// offsets in normalized space. Allocated on the main thread; the
    /// audio thread only reads / mutates existing entries (no growth).
    private var lfoModulation: [FXModulation] = (0..<Const.tracks.count).map { _ in FXModulation() }
    private var trackDelays: [DelayProcessor] = (0..<Const.tracks.count).map { _ in DelayProcessor() }
    private var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }
    private var masterFX = FXState()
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
    private var tempBuf = [Float](repeating: 0, count: 1024)
    private var panBufL = [Float](repeating: 0, count: 1024)
    private var panBufR = [Float](repeating: 0, count: 1024)
    private var masterL = [Float](repeating: 0, count: 1024)
    private var masterR = [Float](repeating: 0, count: 1024)

    // Lock-free per-track peak levels published from the audio callback.
    let meterState = MeterState()

    /// Slice-D modulation assign-mode state. Lives here so any view
    /// with `engine` access can read or mutate it on the main thread.
    let modAssign = ModulationAssignState()

    /// Slice-E lock-free modulation snapshot. Audio writes per block;
    /// FX-panel knobs read at display refresh via `TimelineView`.
    let modMonitor = ModulationMonitorState()

    // UI-side smoothed meter values; observed by MixerWindow.
    let meterUiState: MeterUiState

    private var fadeRamp: [Float] = {
        let count = VoicePool.fadeSamples
        return (0..<count).map { Float(count - $0) / Float(count) }
    }()

    // Playback position
    private var position = SequencerPosition()

    // Sample cache for pre-rendered hits
    private(set) var sampleCache: SampleCache?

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
    }

    /// Initialize synth engines, load defaults, pre-render all samples.
    /// Rendering happens on a background queue; UI gates on `isReady`.
    func initBridge() {
        patternView.loadDefaultsFromEngines()
        let cache = SampleCache()
        sampleCache = cache
        let tracks = patternView.pending.tracks
        let params = patternView.params
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            cache.renderAll(tracks: tracks, userParams: params)
            DispatchQueue.main.async {
                self?.isReady = true
            }
        }
    }

    // MARK: - Playback

    /// Beat-lock synced LFOs to the bar grid. Called from `start()`
    /// before audio kicks off; free LFOs are left alone so toggling
    /// `enabled` doesn't snap to a stale phase.
    func resetSyncedLFOPhases() {
        for lfo in lfos where lfo.rateMode == .sync {
            lfo.phase = 0
        }
    }

    func start() {
        guard isReady, !isPlaying else { return }

        // Copy pending into active
        activePattern = patternView.pending
        position.reset(bpm: activePattern.bpm)
        resetSyncedLFOPhases()
        activePattern.recomputeGrooveSamples(stepSamples: position.stepSamples)
        position.step = -1
        position.sampleInStep = position.stepSamples // force immediate step boundary
        voicePool = VoicePool()
        _needsSwap = false
        masterBusChain.effects = [
            BusCompressor(),
            TapeMachine(sampleRate: Const.sampleRate),
            TransformerSaturation(sampleRate: Const.sampleRate),
            ValveAmplifier(sampleRate: Const.sampleRate),
            ConsoleBusAccumulation(sampleRate: Const.sampleRate),
            BusLimiter()
        ]
        // Disable analog emulation effects by default; the user can enable
        // them via the FX panel master section.
        for effect in masterBusChain.effects {
            if effect is TapeMachine || effect is TransformerSaturation
                || effect is ValveAmplifier || effect is ConsoleBusAccumulation {
                effect.bypass = true
            }
        }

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

        let cache = sampleCache!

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
                voicePool: &self.voicePool,
                sampleCache: cache,
                currentStep: &step,
                trackFX: &self.trackFX,
                lfos: self.lfos,
                lfoModulation: &self.lfoModulation,
                modMonitor: self.modMonitor,
                trackDelays: &self.trackDelays,
                trackReverbs: &self.trackReverbs,
                masterFX: &self.masterFX,
                masterBusChain: self.masterBusChain,
                trackBufL: &self.trackBufL,
                trackBufR: &self.trackBufR,
                tempBuf: &self.tempBuf,
                panBufL: &self.panBufL,
                panBufR: &self.panBufR,
                masterL: &self.masterL,
                masterR: &self.masterR,
                fadeRamp: self.fadeRamp,
                meterState: self.meterState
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
        patternView.toggleStep(track: track, step: step)
    }

    func setBPM(_ bpm: Double) {
        patternView.bpm = bpm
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
        sampleCache?.invalidate(track: patternView.pending.tracks[idx], userParams: params)
    }

    /// Re-render all samples after loading a preset.
    func reRenderAllSamples() {
        sampleCache?.renderAll(tracks: patternView.pending.tracks, userParams: patternView.params)
    }

    func setTrackFX(index: Int, state: FXState) {
        guard index < trackFX.count else { return }
        // Reset filter instances when filter type changes
        if state.filterType != trackFX[index].filterType {
            trackFX[index].filterL = nil
            trackFX[index].filterR = nil
        }
        trackFX[index].filterOn = state.filterOn
        trackFX[index].filterType = state.filterType
        trackFX[index].filterFreq = state.filterFreq
        trackFX[index].filterRes = state.filterRes
        trackFX[index].recalculateFilter(sampleRate: Float(Const.sampleRate))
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

    func setTrackDelay(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackDelays.count else { return }
        trackDelays[index].updateType(type, sampleRate: Const.sampleRate)
        trackDelays[index].updateParams(params)
    }

    func setTrackReverb(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackReverbs.count else { return }
        trackReverbs[index].updateType(type, sampleRate: Const.sampleRate)
        trackReverbs[index].updateParams(params)
    }

    func setMasterFX(state: FXState) {
        if state.filterType != masterFX.filterType {
            masterFX.filterL = nil
            masterFX.filterR = nil
        }
        masterFX.filterOn = state.filterOn
        masterFX.filterType = state.filterType
        masterFX.filterFreq = state.filterFreq
        masterFX.filterRes = state.filterRes
        masterFX.recalculateFilter(sampleRate: Float(Const.sampleRate))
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
        masterBusChain.updateParams(params)
        let bypassed = (params["comp_bypass"] ?? 0) > 0.5
        for effect in masterBusChain.effects {
            if effect is BusCompressor || effect is BusLimiter {
                effect.bypass = bypassed
            }
        }
    }

    func setAnalogParams(_ params: [String: Double]) {
        masterBusChain.updateParams(params)
        for effect in masterBusChain.effects {
            if effect is TapeMachine {
                effect.bypass = (params["tape_bypass"] ?? 0) > 0.5
            } else if effect is TransformerSaturation {
                effect.bypass = (params["xform_bypass"] ?? 0) > 0.5
            } else if effect is ValveAmplifier {
                effect.bypass = (params["valve_bypass"] ?? 0) > 0.5
            } else if effect is ConsoleBusAccumulation {
                effect.bypass = (params["bus_bypass"] ?? 0) > 0.5
            }
        }
    }

    /// Switch synth engine for a track and re-render its sample.
    func setEngine(track: String, engine: any SynthEngine) {
        patternView.setEngine(track: track, engine: engine)
        guard let idx = patternView.pending.trackIndex(for: track) else { return }
        sampleCache?.invalidate(track: patternView.pending.tracks[idx],
                                userParams: patternView.params[track] ?? [:])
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
        sampleCache: SampleCache,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int
    ) -> StereoBuffer {
        audioEngine.pause()
        resetFXState()

        let buffer = AudioExporter.renderWithFX(
            pattern: pattern,
            sampleCache: sampleCache,
            trackIndices: trackIndices,
            steps: steps,
            repetitions: repetitions,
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

    /// Reset per-track and master FX state (filter memory, stutter
    /// buffers) and per-track delay / reverb internal state. Master bus
    /// chain state is left intact -- its effects are mostly stateless
    /// between buffers, and the compressor envelope recovers within one
    /// buffer of live playback.
    private func resetFXState() {
        for i in 0..<trackFX.count {
            trackFX[i].filterL = nil
            trackFX[i].filterR = nil
            trackFX[i].stutterCaptureCount = 0
            trackFX[i].stutterPos = 0
            trackFX[i].stutterCaptured = false
        }
        masterFX.filterL = nil
        masterFX.filterR = nil
        masterFX.stutterCaptureCount = 0
        masterFX.stutterPos = 0
        masterFX.stutterCaptured = false
        for i in 0..<trackDelays.count { trackDelays[i].reset() }
        for i in 0..<trackReverbs.count { trackReverbs[i].reset() }
    }
}

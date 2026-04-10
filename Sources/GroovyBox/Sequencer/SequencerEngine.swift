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

    var isReady: Bool { sampleCache?.isReady ?? false }

    init() {
        self.patternView = PatternView()
    }

    /// Initialize synth engines, load defaults, pre-render all samples.
    func initBridge() {
        patternView.loadDefaultsFromEngines()
        let cache = SampleCache()
        cache.renderAll(tracks: patternView.pending.tracks, userParams: patternView.params)
        sampleCache = cache
    }

    // MARK: - Playback

    func start() {
        guard isReady, !isPlaying else { return }

        // Copy pending into active
        activePattern = patternView.pending
        position.reset(bpm: activePattern.bpm)
        position.step = -1
        position.sampleInStep = position.stepSamples // force immediate step boundary
        voicePool = VoicePool()
        _needsSwap = false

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
                currentStep: &step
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
        } catch {
            print("Failed to start audio engine: \(error)")
        }
    }

    func stop() {
        isPlaying = false
        audioEngine.stop()
        if let node = sourceNode {
            audioEngine.disconnectNodeOutput(node)
            audioEngine.detach(node)
        }
        sourceNode = nil
        currentStep = -1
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

    /// Switch synth engine for a track and re-render its sample.
    func setEngine(track: String, engine: any SynthEngine) {
        patternView.setEngine(track: track, engine: engine)
        guard let idx = patternView.pending.trackIndex(for: track) else { return }
        sampleCache?.invalidate(track: patternView.pending.tracks[idx],
                                userParams: patternView.params[track] ?? [:])
    }
}

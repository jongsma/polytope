import AVFoundation
import Foundation
import PythonKit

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
    private var sampleCache: SampleCache?

    // Public observable state
    let patternView: PatternView
    var isPlaying = false
    var currentStep = -1

    // Bridge for Python synth rendering
    private var bridge: AudioBridge?

    var isReady: Bool { sampleCache?.isReady ?? false }

    init() {
        self.patternView = PatternView()
    }

    /// Initialize Python bridge, load defaults, pre-render all samples.
    func initBridge() {
        guard bridge == nil else { return }
        bridge = AudioBridge()
        bridge?.loadDefaultsForPatternView(patternView)
        let cache = SampleCache(bridge: bridge!)
        cache.renderAll(defaults: patternView.params)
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

            var swap = self.patternView.needsSwap
            var step = self.currentStep

            sequencerRender(
                buffer: bufferList,
                frameCount: Int(frameCount),
                position: &self.position,
                pattern: &self.activePattern,
                pendingPattern: self.patternView.pending,
                needsSwap: &swap,
                voicePool: &self.voicePool,
                sampleCache: cache,
                currentStep: &step
            )

            if !swap {
                self.patternView.needsSwap = false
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
        sampleCache?.invalidate(track: track, newParams: params)
    }
}

// MARK: - AudioBridge Extension

extension AudioBridge {
    func loadDefaultsForPatternView(_ patternView: PatternView) {
        onPythonThread { [self] in
            guard pythonReady, let sequencer = sequencer else { return }

            let pyPattern = sequencer.Pattern()

            let paramDict = pyPattern.params
            for track in Const.tracks {
                let trackParams = paramDict[PythonObject(track)]
                var swiftParams: [String: Double] = [:]
                for key in trackParams.keys() {
                    let k = String(key)!
                    swiftParams[k] = Double(trackParams[key])!
                }
                patternView.params[track] = swiftParams
            }

            let ranges = sequencer.PARAM_RANGES
            for track in Const.tracks {
                let trackRanges = ranges[PythonObject(track)]
                var swiftRanges: [String: ClosedRange<Double>] = [:]
                for key in trackRanges.keys() {
                    let k = String(key)!
                    let tuple = trackRanges[key]
                    let lo = Double(tuple[0])!
                    let hi = Double(tuple[1])!
                    swiftRanges[k] = lo...hi
                }
                patternView.paramRanges[track] = swiftRanges
            }
        }
    }
}

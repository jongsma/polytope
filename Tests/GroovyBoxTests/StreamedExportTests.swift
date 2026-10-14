import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Streamed export")
struct StreamedExportTests {

    static let bassIdx = Const.tracks.firstIndex(of: "bass")!
    static let kickIdx = Const.tracks.firstIndex(of: "kick")!

    /// Every streamed engine, by name (the registry).
    static let streamedNames = StreamedEngines.registry.map(\.name)

    static func engine(named name: String) -> any SynthEngine {
        SynthEngines.all.first { $0.name == name }!
    }

    /// Waveguide uses the deterministic sine-burst exciter; the percussion
    /// engines are seeded, so their defaults are deterministic too.
    static func params(_ name: String) -> [String: Double] {
        name == "Waveguide" ? StreamingIntegrationTests.sineBurst : engine(named: name).defaultParams
    }

    /// Pattern with `name`'s engine on the bass track, on every fourth
    /// step; every other track is silent.
    static func streamedPattern(_ name: String) -> SequencerPattern {
        var pattern = waveguidePattern()
        pattern.tracks[bassIdx].engine = engine(named: name)
        return pattern
    }

    static func setups(_ name: String) -> [GDSPTrackSetup] {
        var s = [GDSPTrackSetup](repeating: GDSPTrackSetup(), count: Int(GDSP_MAX_TRACKS))
        s[bassIdx] = StreamedEngines.setup(engine: engine(named: name), params: params(name),
                                           drift: 0, trackName: "bass")
        return s
    }

    /// A 3 Hz sine on the bass track: `wg_brightness` for Waveguide (B1),
    /// the engine's first LFO target for percussion.
    static func synthLFO(_ name: String, polarity: LFOPolarity? = nil) -> [LFOPersistedConfig] {
        let key = name == "Waveguide" ? "wg_brightness" : StreamedEngines.targetKeys(for: engine(named: name))!.first!
        return [LFOPersistedConfig(
            enabled: true, rateHz: 3, shape: .sine,
            bindings: [LFOBinding(target: LFOTarget(trackIndex: bassIdx, kind: .synth, param: key),
                                  amount: 1)],
            rateMode: .free, division: .quarter, phaseOffset: 0, polarity: polarity)]
    }

    /// Pattern with a sine-burst Waveguide bass (deterministic exciter)
    /// on every fourth step; every other track is silent.
    static func waveguidePattern() -> SequencerPattern {
        var pattern = SequencerPattern()
        pattern.bpm = 120
        for t in pattern.tracks.indices {
            pattern.tracks[t].steps = [Bool](repeating: false, count: pattern.stepCount)
        }
        pattern.tracks[bassIdx].engine = WaveguideEngine()
        for s in stride(from: 0, to: pattern.stepCount, by: 4) {
            pattern.tracks[bassIdx].steps[s] = true
            pattern.tracks[bassIdx].velocities[s] = 0.9
        }
        return pattern
    }

    static func setups() -> [GDSPTrackSetup] {
        var s = [GDSPTrackSetup](repeating: GDSPTrackSetup(), count: Int(GDSP_MAX_TRACKS))
        s[bassIdx] = StreamedEngines.setup(engine: WaveguideEngine(),
                                           params: StreamingIntegrationTests.sineBurst,
                                           drift: 0, trackName: "bass")
        return s
    }

    static func brightnessLFO() -> [LFOPersistedConfig] {
        [LFOPersistedConfig(
            enabled: true, rateHz: 3, shape: .sine,
            bindings: [LFOBinding(target: LFOTarget(trackIndex: bassIdx, kind: .synth,
                                                    param: "wg_brightness"),
                                  amount: 1)],
            rateMode: .free, division: .quarter, phaseOffset: 0)]
    }

    static func cache(for pattern: SequencerPattern) -> SampleCache {
        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        return cache
    }

    static func renderWithFX(_ pattern: SequencerPattern, cache: SampleCache, indices: [Int],
                             setups: [GDSPTrackSetup] = [],
                             lfoConfigs: [LFOPersistedConfig] = []) -> StereoBuffer {
        var trackFX = (0..<pattern.tracks.count).map { _ in FXState() }
        let delays = (0..<pattern.tracks.count).map { _ in DelayProcessor() }
        let reverbs = (0..<pattern.tracks.count).map { _ in ReverbProcessor() }
        var masterFX = FXState()
        return AudioExporter.renderWithFX(
            pattern: pattern, sampleCache: cache, trackIndices: indices,
            steps: 16, repetitions: 1, setups: setups, lfoConfigs: lfoConfigs,
            trackFX: &trackFX, trackDelays: delays, trackReverbs: reverbs,
            masterFX: &masterFX, masterBusChain: MasterBusChain(),
            sampleRate: Const.sampleRate)
    }

    static func peak(_ b: StereoBuffer) -> Float {
        max(b.left.map(abs).max() ?? 0, b.right.map(abs).max() ?? 0)
    }

    @Test("streamed track exports audio", arguments: streamedNames)
    func streamedTrackExportsAudio(name: String) {
        let pattern = Self.streamedPattern(name)
        let cache = Self.cache(for: pattern)
        let out = Self.renderWithFX(pattern, cache: cache, indices: [Self.bassIdx],
                                    setups: Self.setups(name))
        let samplesPerStep = Int(round(Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0))
        #expect(out.left.count == samplesPerStep * 16)
        #expect(out.right.count == out.left.count)
        #expect(Self.peak(out) > 0.01)

        let dry = AudioExporter.render(pattern: pattern, sampleCache: cache,
                                       trackIndices: [Self.bassIdx], steps: 16, repetitions: 1,
                                       setups: Self.setups(name))
        #expect(dry.left.count == out.left.count)
        #expect(Self.peak(dry) > 0.01)

        let stems = AudioExporter.renderStems(pattern: pattern, sampleCache: cache,
                                              trackIndices: [Self.bassIdx], steps: 16,
                                              repetitions: 1, setups: Self.setups(name))
        #expect(stems.count == 1)
        #expect(Self.peak(stems[0]) > 0.01)
    }

    @Test("synth LFO polarity changes the exported streamed audio", arguments: streamedNames)
    func synthPolarityChangesExport(name: String) {
        let pattern = Self.streamedPattern(name)
        let cache = Self.cache(for: pattern)
        let bi = Self.renderWithFX(pattern, cache: cache, indices: [Self.bassIdx],
                                   setups: Self.setups(name),
                                   lfoConfigs: Self.synthLFO(name, polarity: .bipolar))
        let uni = Self.renderWithFX(pattern, cache: cache, indices: [Self.bassIdx],
                                    setups: Self.setups(name),
                                    lfoConfigs: Self.synthLFO(name, polarity: .unipolar))
        var diff: Float = 0, ref: Float = 0
        for i in bi.left.indices {
            diff += (bi.left[i] - uni.left[i]) * (bi.left[i] - uni.left[i])
            ref += bi.left[i] * bi.left[i]
        }
        let rel = (diff / max(ref, 1e-12)).squareRoot()
        #expect(rel > 0.05, "\(name): polarity changed the export by \(rel)")
    }

    @Test("synth LFO binding changes the exported streamed audio", arguments: streamedNames)
    func synthBindingChangesExport(name: String) {
        let pattern = Self.streamedPattern(name)
        let cache = Self.cache(for: pattern)
        let plain = Self.renderWithFX(pattern, cache: cache, indices: [Self.bassIdx],
                                      setups: Self.setups(name))
        let plainAgain = Self.renderWithFX(pattern, cache: cache, indices: [Self.bassIdx],
                                           setups: Self.setups(name))
        // Deterministic baseline, so a difference below is the binding.
        #expect(plain.left == plainAgain.left)

        let modulated = Self.renderWithFX(pattern, cache: cache, indices: [Self.bassIdx],
                                          setups: Self.setups(name), lfoConfigs: Self.synthLFO(name))
        #expect(Self.peak(modulated) > 0.01)
        var diff: Float = 0
        for i in plain.left.indices { diff = max(diff, abs(plain.left[i] - modulated.left[i])) }
        #expect(diff > 0.001, "\(name): binding changed the export by \(diff)")

        // A disabled LFO leaves the export as it was.
        var off = Self.synthLFO(name)
        off[0].enabled = false
        let disabled = Self.renderWithFX(pattern, cache: cache, indices: [Self.bassIdx],
                                         setups: Self.setups(name), lfoConfigs: off)
        #expect(disabled.left == plain.left)
    }

    @Test("non-streamed tracks export exactly as before")
    func nonStreamedTracksUnchanged() {
        var pattern = Self.waveguidePattern()
        pattern.tracks[Self.kickIdx].engine = CachedTestEngine()
        pattern.tracks[Self.kickIdx].steps[0] = true
        pattern.tracks[Self.kickIdx].velocities[0] = 0.8
        let cache = Self.cache(for: pattern)
        let kick = [Self.kickIdx]

        // Reference: the pre-change mixing of one single-stem hit at step 0
        // (sample * pan law * velocity * gain, then the soft clip).
        let track = pattern.tracks[Self.kickIdx]
        let n = Int(round(Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0)) * 16
        var refL = [Float](repeating: 0, count: n)
        var refR = [Float](repeating: 0, count: n)
        if let sample = cache.hitSample(for: "kick") {
            let lg = min(1.0, 1.0 - track.pan) * track.velocities[0] * track.gain
            let rg = min(1.0, 1.0 + track.pan) * track.velocities[0] * track.gain
            for s in 0..<min(sample.count, n) {
                refL[s] += sample.data[s] * lg
                refR[s] += sample.data[s] * rg
            }
        }
        for i in 0..<n {
            refL[i] = tanh(refL[i]) * Const.softClipCeiling
            refR[i] = tanh(refR[i]) * Const.softClipCeiling
        }

        // Streamed setups and a synth LFO on another track change nothing.
        let dryPlain = AudioExporter.render(pattern: pattern, sampleCache: cache,
                                            trackIndices: kick, steps: 16, repetitions: 1)
        let dryStream = AudioExporter.render(pattern: pattern, sampleCache: cache,
                                             trackIndices: kick, steps: 16, repetitions: 1,
                                             setups: Self.setups(),
                                             lfoConfigs: Self.brightnessLFO())
        #expect(Self.peak(dryPlain) > 0.01)
        #expect(dryPlain.left == refL)
        #expect(dryPlain.right == refR)
        #expect(dryStream.left == refL)
        #expect(dryStream.right == refR)

        let wetPlain = Self.renderWithFX(pattern, cache: cache, indices: kick)
        let wetStream = Self.renderWithFX(pattern, cache: cache, indices: kick,
                                          setups: Self.setups(), lfoConfigs: Self.brightnessLFO())
        #expect(wetPlain.left == wetStream.left)
        #expect(wetPlain.right == wetStream.right)
    }

    @Test("export resolves synth slots from the track engine")
    func exportResolvesSynthSlots() {
        let pattern = Self.waveguidePattern()
        let bright = LFOTarget(trackIndex: Self.bassIdx, kind: .synth, param: "wg_brightness")
        #expect(StreamedEngines.synthSlot(for: bright, in: pattern) == 2)
        let missing = LFOTarget(trackIndex: Self.bassIdx, kind: .synth, param: "fm_ratio")
        #expect(StreamedEngines.synthSlot(for: missing, in: pattern) == -1)
        let notStreamed = LFOTarget(trackIndex: Self.kickIdx, kind: .synth, param: "wg_brightness")
        #expect(StreamedEngines.synthSlot(for: notStreamed, in: pattern) == -1)
    }
}

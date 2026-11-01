import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Every streamed engine exports through `makeExportSnapshot` +
/// `OfflineRender.render` (`ExportTestSupport`), with its Sound-knob LFOs.
@Suite("Streamed engine export")
@MainActor
struct StreamedEngineExportTests {

    static let bassIdx = Const.tracks.firstIndex(of: "bass")!
    static let kickIdx = Const.tracks.firstIndex(of: "kick")!

    /// Every streamed engine, by name (the registry).
    nonisolated static let streamedNames = StreamedEngines.registry.map(\.name)

    static func engine(named name: String) -> any SynthEngine {
        TestEngines.named(name)!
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
    /// the engine's first LFO target for percussion. The synth slot is
    /// resolved against `pattern`, as the app does when it binds.
    static func synthLFO(_ name: String, pattern: SequencerPattern,
                         polarity: LFOPolarity = .bipolar) -> [LFO] {
        let key = name == "Waveguide" ? "wg_brightness" : StreamedEngines.targetKeys(for: engine(named: name))!.first!
        var target = LFOTarget(trackIndex: bassIdx, kind: .synth, param: key)
        StreamedEngines.resolve(&target, in: pattern)
        let lfo = LFO(enabled: true, rateHz: 3, shape: .sine)
        lfo.rateMode = .free
        lfo.polarity = polarity
        lfo.bindings = [LFOBinding(target: target, amount: 1)]
        return [lfo]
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

    /// A LOOP export with the engine's default FX and master bus.
    static func renderWithFX(_ pattern: SequencerPattern, indices: [Int],
                             setups: [GDSPTrackSetup], lfos: [LFO] = []) -> StereoBuffer {
        ExportTestSupport.mix(pattern: pattern, trackIndices: indices, setups: setups,
                              lfos: lfos, dry: false, tail: .loop)
    }

    static func peak(_ b: StereoBuffer) -> Float {
        max(b.left.map(abs).max() ?? 0, b.right.map(abs).max() ?? 0)
    }

    @Test("streamed track exports audio", arguments: streamedNames)
    func streamedTrackExportsAudio(name: String) {
        let pattern = Self.streamedPattern(name)
        let out = Self.renderWithFX(pattern, indices: [Self.bassIdx],
                                    setups: Self.setups(name))
        let samplesPerStep = Int(round(Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0))
        #expect(out.left.count == samplesPerStep * 16)
        #expect(out.right.count == out.left.count)
        #expect(Self.peak(out) > 0.01)

        let dry = ExportTestSupport.mix(pattern: pattern, trackIndices: [Self.bassIdx],
                                        setups: Self.setups(name), dry: true)
        #expect(dry.left.count == out.left.count)
        #expect(Self.peak(dry) > 0.01)

        let stems = ExportTestSupport.render(pattern: pattern, trackIndices: [Self.bassIdx],
                                             setups: Self.setups(name), dry: false,
                                             output: .stems)
        #expect(stems.count == 1)
        #expect(Self.peak(stems[0]) > 0.01)
    }

    @Test("synth LFO polarity changes the exported streamed audio", arguments: streamedNames)
    func synthPolarityChangesExport(name: String) {
        let pattern = Self.streamedPattern(name)
        let bi = Self.renderWithFX(pattern, indices: [Self.bassIdx],
                                   setups: Self.setups(name),
                                   lfos: Self.synthLFO(name, pattern: pattern, polarity: .bipolar))
        let uni = Self.renderWithFX(pattern, indices: [Self.bassIdx],
                                    setups: Self.setups(name),
                                    lfos: Self.synthLFO(name, pattern: pattern, polarity: .unipolar))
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
        let plain = Self.renderWithFX(pattern, indices: [Self.bassIdx],
                                      setups: Self.setups(name))
        let plainAgain = Self.renderWithFX(pattern, indices: [Self.bassIdx],
                                           setups: Self.setups(name))
        // Deterministic baseline, so a difference below is the binding.
        #expect(plain.left == plainAgain.left)

        let modulated = Self.renderWithFX(pattern, indices: [Self.bassIdx],
                                          setups: Self.setups(name), lfos: Self.synthLFO(name, pattern: pattern))
        #expect(Self.peak(modulated) > 0.01)
        var diff: Float = 0
        for i in plain.left.indices { diff = max(diff, abs(plain.left[i] - modulated.left[i])) }
        #expect(diff > 0.001, "\(name): binding changed the export by \(diff)")

        // A disabled LFO leaves the export as it was.
        let off = Self.synthLFO(name, pattern: pattern)
        off[0].enabled = false
        let disabled = Self.renderWithFX(pattern, indices: [Self.bassIdx],
                                         setups: Self.setups(name), lfos: off)
        #expect(disabled.left == plain.left)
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

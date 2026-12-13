import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The filter bank wired into the C++ track-FX chain, the engine and export.
@Suite("Filter integration")
struct FilterIntegrationTests {
    static func block(_ x: [Float], from: Int, _ n: Int) -> [Float] { Array(x[from..<(from + n)]) }

    @Test("removing a FREQ modulation returns the cutoff")
    func noStuckCutoff() {
        var controls = FXControls.defaults
        controls.filterOn = true
        controls.filterFreq = 200
        controls.filterRes = 0.707
        let chain = TrackFXChain(sampleRate: 44100), refChain = TrackFXChain(sampleRate: 44100)
        chain.adopt(lane: 0, controls)
        refChain.adopt(lane: 0, controls)
        let table = ModOffsetTable(trackCount: 1)
        let tone = renderSine(freq: 2000, amp: 0.3, seconds: 2)
        var out: [Float] = [], ref: [Float] = []
        for b in 0..<(tone.count / 512) {
            table.zero()
            if b < 40 { table.add(0.6, track: 0, target: .filterFreq) }   // modulated, then released
            let m = table.modulation(track: 0)
            var l = Self.block(tone, from: b * 512, 512), r = l
            chain.process(lane: 0, left: &l, right: &r, count: 512, stepSamples: 5000,
                          modulation: m.hasAnyOffset ? table.fxRow(track: 0) : nil, voices: nil)
            out += l
            var rl = Self.block(tone, from: b * 512, 512), rr = rl
            refChain.process(lane: 0, left: &rl, right: &rr, count: 512, stepSamples: 5000,
                             modulation: nil, voices: nil)
            ref += rl
        }
        let tail = Array(out.suffix(22050)), refTail = Array(ref.suffix(22050))
        let got = harmonicAmplitude(signal: tail, bin: 1000, fundamental: 2000, sr: 44100)
        let want = harmonicAmplitude(signal: refTail, bin: 1000, fundamental: 2000, sr: 44100)
        #expect(abs(20 * log10(got / want)) < 0.5, "after release: \(got) vs \(want)")
    }

    @Test("DRIVE modulation reaches the filter")
    func driveModulation() {
        var controls = FXControls.defaults
        controls.filterOn = true
        controls.filterFreq = 19000
        let tone = renderSine(freq: 100, amp: 0.25, seconds: 1)
        func run(_ offset: Double) -> Float {
            let chain = TrackFXChain(sampleRate: 44100)
            chain.adopt(lane: 0, controls)
            let table = ModOffsetTable(trackCount: 1)
            var out: [Float] = []
            for b in 0..<(tone.count / 512) {
                table.zero()
                table.add(offset, track: 0, target: .filterDrive)
                var l = Self.block(tone, from: b * 512, 512), r = l
                chain.process(lane: 0, left: &l, right: &r, count: 512, stepSamples: 5000,
                              modulation: table.fxRow(track: 0), voices: nil)
                out += l
            }
            withExtendedLifetime(table) {}
            let w = Array(out.suffix(22050))
            return harmonicAmplitude(signal: w, bin: 150, fundamental: 100, sr: 44100)  // H3 = 300 Hz
        }
        #expect(run(1) > 10 * run(0))
    }

    @Test("export applies the track filter")
    @MainActor
    func exportFilters() { exportHF(head: nil) }

    @Test("export starts filtered, with no fade-in at the head")
    @MainActor
    func exportHeadIsFiltered() { exportHF(head: 256) }

    /// RING OUT starts cold (no warm-up pass), so its head shows whether the
    /// filter starts at its settings. Compared over the pattern length.
    @MainActor
    func exportHF(head: Int?) {
        var pattern = SequencerPattern()
        pattern.bpm = 120
        let idx = pattern.trackIndex(for: "snare") ?? 1
        pattern.tracks[idx].engine = DualOscNoise()
        pattern.tracks[idx].steps = [Bool](repeating: true, count: Const.maxSteps)
        pattern.tracks[idx].velocities = [Float](repeating: 0.8, count: Const.maxSteps)
        let length = SequencerPosition.stepSamples(bpm: pattern.bpm) * 16
        func render(filterOn: Bool) -> [Float] {
            let out = ExportTestSupport.mix(pattern: pattern, trackIndices: [idx], dry: false,
                                            tail: .ringOut) { engine in
                var ui = engine.patternView.trackFX("snare")
                ui.filterOn = filterOn
                ui.filterFreq = 300
                ui.filterRes = 0.707
                engine.patternView.setTrackFX("snare", ui)
            }
            return Array(out.left.prefix(length))
        }
        let open = render(filterOn: false), closed = render(filterOn: true)
        // High-frequency energy (first difference) drops with an LP at 300 Hz.
        func hf(_ x: [Float]) -> Float { let x = head.map { Array(x.prefix($0)) } ?? x; return zip(x.dropFirst(), x).map { ($0 - $1) * ($0 - $1) }.reduce(0, +) }
        #expect(hf(closed) < 0.25 * hf(open), "closed \(hf(closed)) open \(hf(open))")
    }
}

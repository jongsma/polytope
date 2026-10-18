import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The filter bank wired into FXProcessor, the engine and export.
@Suite("Filter integration")
struct FilterIntegrationTests {
    static func block(_ x: [Float], from: Int, _ n: Int) -> [Float] { Array(x[from..<(from + n)]) }

    @Test("removing a FREQ modulation returns the cutoff")
    func noStuckCutoff() {
        var state = FXState()
        state.filterOn = true
        state.filterFreq = 200
        state.filterRes = 0.707
        let bank = FilterBank(sampleRate: 44100), refBank = FilterBank(sampleRate: 44100)
        let table = ModOffsetTable(trackCount: 1)
        let tone = renderSine(freq: 2000, amp: 0.3, seconds: 2)
        var out: [Float] = [], ref: [Float] = []
        var refState = state
        for b in 0..<(tone.count / 512) {
            table.zero()
            if b < 40 { table.add(0.6, track: 0, target: .filterFreq) }   // modulated, then released
            let m = table.modulation(track: 0)
            var l = Self.block(tone, from: b * 512, 512), r = l
            FXProcessor.process(left: &l, right: &r, count: 512, state: &state, stepSamples: 5000,
                                filter: bank, channel: 0, modulation: m.hasAnyOffset ? m : nil)
            out += l
            var rl = Self.block(tone, from: b * 512, 512), rr = rl
            FXProcessor.process(left: &rl, right: &rr, count: 512, state: &refState, stepSamples: 5000,
                                filter: refBank, channel: 0)
            ref += rl
        }
        let tail = Array(out.suffix(22050)), refTail = Array(ref.suffix(22050))
        let got = harmonicAmplitude(signal: tail, bin: 1000, fundamental: 2000, sr: 44100)
        let want = harmonicAmplitude(signal: refTail, bin: 1000, fundamental: 2000, sr: 44100)
        #expect(abs(20 * log10(got / want)) < 0.5, "after release: \(got) vs \(want)")
    }

    @Test("DRIVE modulation reaches the filter")
    func driveModulation() {
        var state = FXState()
        state.filterOn = true
        state.filterFreq = 19000
        let tone = renderSine(freq: 100, amp: 0.25, seconds: 1)
        func run(_ offset: Double) -> Float {
            let bank = FilterBank(sampleRate: 44100)
            let table = ModOffsetTable(trackCount: 1)
            var st = state, out: [Float] = []
            for b in 0..<(tone.count / 512) {
                table.zero()
                table.add(offset, track: 0, target: .filterDrive)
                var l = Self.block(tone, from: b * 512, 512), r = l
                FXProcessor.process(left: &l, right: &r, count: 512, state: &st, stepSamples: 5000,
                                    filter: bank, channel: 0, modulation: table.modulation(track: 0))
                out += l
            }
            let w = Array(out.suffix(22050))
            return harmonicAmplitude(signal: w, bin: 150, fundamental: 100, sr: 44100)  // H3 = 300 Hz
        }
        #expect(run(1) > 10 * run(0))
    }

    @Test("export applies the track filter")
    func exportFilters() { exportHF(head: nil) }

    @Test("export starts filtered, with no fade-in at the head")
    func exportHeadIsFiltered() { exportHF(head: 256) }

    func exportHF(head: Int?) {
        var pattern = SequencerPattern()
        pattern.bpm = 120
        let idx = pattern.trackIndex(for: "snare") ?? 1
        pattern.tracks[idx].engine = DualOscNoise()
        pattern.tracks[idx].steps = [Bool](repeating: true, count: pattern.stepCount)
        pattern.tracks[idx].velocities = [Float](repeating: 0.8, count: pattern.stepCount)
        pattern.recomputeGrooveSamples(stepSamples: 0)
        let setups = AudioExporterTests().makeStreamedSetups(pattern: pattern)
        func render(filterOn: Bool) -> [Float] {
            var trackFX = (0..<pattern.tracks.count).map { _ in FXState() }
            trackFX[idx].filterOn = filterOn
            trackFX[idx].filterFreq = 300
            trackFX[idx].filterRes = 0.707
            var masterFX = FXState()
            let chain = MasterBusChain()
            return AudioExporter.renderWithFX(
                pattern: pattern, trackIndices: [idx], steps: 16, repetitions: 1, setups: setups,
                trackFX: &trackFX,
                trackDelays: (0..<pattern.tracks.count).map { _ in DelayProcessor() },
                trackReverbs: (0..<pattern.tracks.count).map { _ in ReverbProcessor() },
                masterFX: &masterFX, masterBusChain: chain, sampleRate: Const.sampleRate).left
        }
        let open = render(filterOn: false), closed = render(filterOn: true)
        // High-frequency energy (first difference) drops with an LP at 300 Hz.
        func hf(_ x: [Float]) -> Float { let x = head.map { Array(x.prefix($0)) } ?? x; return zip(x.dropFirst(), x).map { ($0 - $1) * ($0 - $1) }.reduce(0, +) }
        #expect(hf(closed) < 0.25 * hf(open), "closed \(hf(closed)) open \(hf(open))")
    }
}

import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Portable libm follow-up, R-1: the prime and export paths
/// (`FilterBank.primeTracks`, `ExportSnapshot`) take their filter targets
/// from `FXProcessor.filterParams`, which reads them from the C seam
/// `gdsp_fx_filter_targets`, the computation the audio runs every block.
/// So a primed or exported filter starts on exactly the audio's own
/// targets, and the Foundation `ModTarget.modulated` is left to the
/// display.
@Suite("Filter prime uses the C seam") @MainActor
struct FilterPrimeUsesSeamTests {

    static func same(_ a: Float, _ b: Float) -> Bool { a.bitPattern == b.bitPattern || (a.isNaN && b.isNaN) }

    /// The seam's targets for `c` under `row` (nil: no offsets).
    static func seam(_ c: FXControls, _ row: UnsafePointer<Double>?) -> GDSPFilterParams {
        var cc = c.gdsp
        var p = GDSPFilterParams()
        gdsp_fx_filter_targets(&cc, row, &p, nil)
        return p
    }

    /// A FREQ and offset where the Foundation knob law and the portable one
    /// round to different Floats (found by a 60M-point seeded search: 1
    /// hit; the cutoff is 520.6473 on the seam, 520.64734 on Foundation).
    /// Seeded points alone almost never differ after the Float rounding.
    nonisolated static let splitFreq = Float(bitPattern: 0x453E_E5AB)            // 3054.354248046875
    nonisolated static let splitOffset = Double(bitPattern: 0xBFD0_645B_3331_7D68) // -0.25612525939319264

    @Test("filterParams equals gdsp_fx_filter_targets bit for bit")
    func primeEqualsSeam() {
        #expect(Double(Self.splitFreq) == 3054.354248046875)
        #expect(Self.splitOffset.bitPattern == 13821657599263735144)
        var rng = SplitMix64(seed: 0x5EA4)
        func unit() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        var mismatches = 0
        for i in 0...500 {
            var c = FXControls.defaults
            c.filterOn = i % 3 != 0
            c.filterType = i % 4
            c.filterModel = (i / 4) % 3
            c.filterSlope = (i / 12) % 2
            c.filterVoice = (i / 24) % 2
            c.filterFreq = Float(20 * pow(1000, unit()))
            c.filterRes = Float(0.5 + 19.5 * unit())
            c.filterDrive = Float(unit())
            c.filterBass = Float(unit())
            let table = ModOffsetTable(trackCount: 1)
            let offsets: [ModTarget: Double] = [
                .filterFreq: unit() * 2 - 1, .filterRes: unit() * 2 - 1,
                .filterDrive: unit() * 2 - 1, .filterBass: unit() * 2 - 1,
            ]
            for (t, v) in offsets { table.set(v, track: 0, target: t) }
            if i == 500 {
                c.filterOn = true
                c.filterFreq = Self.splitFreq
                table.set(Self.splitOffset, track: 0, target: .filterFreq)
            }
            for useRow in [true, false] {
                let row = table.modulation(track: 0)
                let a = FXProcessor.filterParams(controls: c, modulation: useRow ? row : nil)
                let b = Self.seam(c, useRow ? table.fxRow(track: 0) : nil)
                let ok = a.on == b.on && a.model == b.model && a.type == b.type
                    && Self.same(a.cutoffHz, b.cutoffHz) && Self.same(a.res, b.res)
                    && Self.same(a.drive, b.drive) && a.slope == b.slope
                    && Self.same(a.bass, b.bass) && a.voice == b.voice
                if !ok {
                    mismatches += 1
                    if mismatches <= 3 { Issue.record("controls \(i) row \(useRow): filterParams \(a) seam \(b)") }
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of 1002")
    }

    /// The app's prime path (`FilterBank.primeTracks`, RING OUT and Play
    /// from a song row) leaves a channel in the state the seam's targets
    /// prime, at the split point and over seeded points.
    @Test("primeTracks primes the seam's targets")
    func primeTracksUsesSeam() {
        var rng = SplitMix64(seed: 0x9817)
        func unit() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        var mismatches = 0
        for i in 0...100 {
            var c = FXControls.defaults
            c.filterOn = true
            c.filterModel = i % 3
            c.filterFreq = i == 0 ? Self.splitFreq : Float(20 * pow(1000, unit()))
            c.filterRes = Float(0.5 + 19.5 * unit())
            let table = ModOffsetTable(trackCount: 1)
            table.set(i == 0 ? Self.splitOffset : unit() * 2 - 1, track: 0, target: .filterFreq)
            table.set(unit() * 2 - 1, track: 0, target: .filterRes)
            let app = FilterBank(sampleRate: 48000)
            app.primeTracks(controls: [c], modulation: table)
            let ref = FilterBank(sampleRate: 48000)
            let target = Self.seam(c, table.fxRow(track: 0))
            ref.prime(channel: 0, params: target)
            // One block through both at the seam's targets: equal state
            // renders equal bits.
            var la = (0..<512).map { Float(sin(Double($0) * 0.37)) * 0.5 }, ra = la
            var lb = la, rb = la
            var p = target
            gdsp_filter_process(app.handle, 0, &la, &ra, 512, &p)
            gdsp_filter_process(ref.handle, 0, &lb, &rb, 512, &p)
            let a = gdsp_debug_filter_cutoff_hz(app.handle, 0), b = gdsp_debug_filter_cutoff_hz(ref.handle, 0)
            if a.bitPattern != b.bitPattern || la != lb || ra != rb {
                mismatches += 1
                if mismatches <= 3 { Issue.record("case \(i): primed cutoff \(a) against the seam's \(b)") }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of 101")
    }

    /// RING OUT primes the track filters to block 0's modulated targets
    /// through the app's path (`FilterBank.primeTracks`); the playback
    /// reference here primes the live filters from the seam directly. This
    /// pins export == seam-primed playback; it is not red on the old code
    /// (its LFO points round to the same floats on both paths). The real
    /// R-1 guards are `primeTracksUsesSeam` and `primeEqualsSeam`.
    @Test("a RING OUT export with a modulated filter equals playback bit for bit")
    func ringOutEqualsPlayback() {
        typealias O = OfflineRenderTests
        let rig = O.makeRig(hits: [O.kick: [0, 4, 8, 12]]) { e in
            O.editFX(e, O.kick) { $0.filterOn = true; $0.filterFreq = 800; $0.filterRes = 6 }
            O.bind(e.lfos[0], track: O.kick, .filterFreq, amount: 0.37, sync: .bars1)
            O.bind(e.lfos[1], track: O.kick, .filterRes, amount: 0.29, sync: .half)
        }
        let engine = rig.engine
        var position = SequencerPosition()
        let bpm = engine.patternView.pending.bpm
        position.reset(bpm: bpm)
        position.armForStart()
        let table = OfflineRender.blockZeroModulation(
            lfos: engine.lfos, bpm: bpm, gridSteps: position.gridSteps(afterFrames: OfflineRender.blockSize),
            frames: OfflineRender.blockSize)
        let fx = engine.testTrackFXStates
        for i in fx.indices {
            let row = table.modulation(track: i)
            engine.filterBank.prime(channel: i, params: Self.seam(fx[i].controls,
                                                                  row.hasAnyOffset ? table.fxRow(track: i) : nil))
        }
        let k = O.index(O.kick)
        let m0 = Self.seam(fx[k].controls, table.fxRow(track: k)).cutoffHz
        #expect(abs(m0 - 800) / 800 > 0.01, "block 0 is modulated: m0 \(m0)")
        let S = O.stepSamples(rig)
        let N = 16 * S
        let file = O.export(rig, tail: .ringOut)[0]
        let live = O.playback(rig, samples: N)
        #expect(O.peak(file.left[0..<N]) > 1e-3, "audible")
        let dl = zip(file.left[0..<N], live.l).filter { $0.0.bitPattern != $0.1.bitPattern }.count
        let dr = zip(file.right[0..<N], live.r).filter { $0.0.bitPattern != $0.1.bitPattern }.count
        #expect(dl == 0 && dr == 0, "\(dl) / \(dr) samples differ; max diff \(O.maxDiff(Array(file.left[0..<N]), live.l))")
    }
}

import Testing
import GroovyDSP
@testable import GroovyBox

/// Guards for the filter's steady-block path (filter follow-ups C2):
/// steady renders of every engine, a schedule that steps every control
/// (steady 4-block FREQ spans between the changes), and chunk invariance.
/// They were FNV pins of both channels (C2's bit-identity proof); since C3
/// they are tolerance references of both channels (`FilterReference`).
@Suite("Filter steady identity")
struct FilterSteadyIdentityTests {
    typealias T = FilterTest
    static let svf = Int32(GDSP_FILTER_MODEL_SVF), ladder = Int32(GDSP_FILTER_MODEL_LADDER)
    static let scream = Int32(GDSP_FILTER_MODEL_SCREAM)
    static let clip = Int32(GDSP_FILTER_VOICE_CLIP), diode = Int32(GDSP_FILTER_VOICE_DIODE)
    static let s12 = Int32(GDSP_FILTER_SLOPE_12), s24 = Int32(GDSP_FILTER_SLOPE_24)
    static let lp = Int32(GDSP_FILTER_LP), hp = Int32(GDSP_FILTER_HP)
    static let bp = Int32(GDSP_FILTER_BP), notch = Int32(GDSP_FILTER_NOTCH)

    /// Steady params, held every block.
    static let cases: [(name: String, params: GDSPFilterParams)] = [
        ("svf12", T.params(type: bp, cutoff: 1500, res: 12, drive: 0.6, model: svf, slope: s12, bass: 1)),
        ("svf24", T.params(type: lp, cutoff: 800, res: 14, drive: 0, model: svf, slope: s24, bass: 1)),
        ("ladder24", T.params(type: lp, cutoff: 800, res: 18, drive: 0.3, model: ladder, slope: s24, bass: 0.5)),
        ("ladder12notch", T.params(type: notch, cutoff: 1200, res: 6, drive: 0, model: ladder, slope: s12, bass: 1)),
        ("clip24", T.params(type: hp, cutoff: 600, res: 17, drive: 0.5, model: scream, slope: s24, bass: 1,
                            voice: clip)),
        ("diode24", T.params(type: lp, cutoff: 500, res: 18.5, drive: 0.5, model: scream, slope: s24, bass: 1,
                             voice: diode)),
    ]
    static var caseNames: [String] { cases.map(\.name) }
    static func params(_ name: String) -> GDSPFilterParams { cases.first { $0.name == name }!.params }

    // References: `FilterReference.steady*` and `.switching` (C3 tolerance
    // references, recorded from the drift-on FNV pins; the C2 guards were
    // FNV pins recorded before C2). Update only for an intended DSP change.

    /// Block `b` of the switching schedule: FREQ steps every 4 blocks
    /// (steady spans), RES, MODEL, VOICE, SLOPE, TYPE, DRIVE and BASS on
    /// their own periods, off for blocks 40...43. Blocks 0 / 1 (fresh bank)
    /// and 44 / 45 (re-primed after the off) are SVF then SCREAM, so a
    /// scream voicing starts from a stale k on both unprimed paths.
    static func switchingSchedule(_ b: Int) -> GDSPFilterParams {
        var model = [svf, ladder, scream][(b / 7) % 3]
        if b == 0 || b == 44 { model = svf }
        if b == 1 || b == 45 { model = scream }
        return GDSPFilterParams(
            on: (40...43).contains(b) ? 0 : 1, model: model, type: Int32((b / 11) % 4),
            cutoffHz: 300 + Float(b / 4) * 90, res: [2, 9, 14, 18.5][(b / 3) % 4],
            drive: [0, 0.3, 1][(b / 9) % 3], slope: Int32((b / 6) % 2), bass: [0.6, 1][(b / 13) % 2],
            voice: Int32((b / 5) % 2))
    }

    static let steadyRefs: [String: [Float]] = [
        "svf12": FilterReference.steadySvf12, "svf24": FilterReference.steadySvf24,
        "ladder24": FilterReference.steadyLadder24, "ladder12notch": FilterReference.steadyLadder12notch,
        "clip24": FilterReference.steadyClip24, "diode24": FilterReference.steadyDiode24,
    ]

    @Test("a steady render is pinned per engine", arguments: caseNames)
    func steadyRender(name: String) {
        let x = FilterBankTests.seededNoise(seed: 42, count: T.sr)
        let y = T.renderStereo(x, params: Self.params(name))
        #expect(rmsDb(y.left) > -60 && rmsDb(y.right) > -60, "\(name) is audible")
        FilterReference.check("steady " + name, FilterReference.summary(stereo: y), Self.steadyRefs[name] ?? [])
    }

    @Test("the switching schedule is pinned")
    func switchingRender() {
        let x = FilterBankTests.seededNoise(seed: 42, count: 2 * T.sr)
        let y = T.renderStereo(x, params: Self.switchingSchedule(0), schedule: Self.switchingSchedule)
        #expect(y.left.allSatisfy { $0.isFinite } && y.right.allSatisfy { $0.isFinite })
        #expect(rmsDb(y.left) > -60 && rmsDb(y.right) > -60, "switching is audible")
        FilterReference.check("switching", FilterReference.summary(stereo: y), FilterReference.switching)
    }

    @Test("a steady render is the same in one call as in 512-frame blocks",
          arguments: ["ladder24", "diode24", "clip24", "ladder12notch"])
    func chunkInvarianceSteady(name: String) {
        let x = FilterBankTests.seededNoise(seed: 42, count: T.sr)
        let p = Self.params(name)
        // The single call is block 0 of a fresh channel (its on-gain fades in), so it is not steady on purpose:
        // it runs the per-frame path the 512-frame blocks skip from block 1 on. The steady-path counter
        // proves both: a fresh channel primed at full gain would make the single call steady too, and the
        // comparison would then pit the steady path against itself.
        let wholeBank = FilterBank(sampleRate: T.sr), blocksBank = FilterBank(sampleRate: T.sr)
        let whole = T.renderStereo(x, params: p, block: x.count, bank: wholeBank)
        let blocks = T.renderStereo(x, params: p, bank: blocksBank)
        #expect(gdsp_debug_filter_steady_blocks(wholeBank.handle, 0) == 0, "\(name): the single call was steady")
        #expect(gdsp_debug_filter_steady_blocks(blocksBank.handle, 0) > 0, "\(name): no 512-frame block was steady")
        #expect(rmsDb(blocks.left) > -60, "\(name) is audible")
        #expect(whole.left == blocks.left, "\(name) left")
        #expect(whole.right == blocks.right, "\(name) right")
    }
}

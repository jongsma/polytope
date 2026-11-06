import Foundation
@testable import GroovyBox
import GroovyDSP

/// Click harness (B1 method, plan ruling 6). One hit every 0.25 s (all on
/// bank seed 0, `gdsp_debug_pin_seed`), with a
/// 4 Hz full-depth sine on one slot's offsets, for 3 s of 512-frame blocks.
/// It returns the worst curvature-spike ratio after `cut` samples of each
/// trigger, with smoothing on (shipped) and off (mutant).
enum StreamedSweep {
    static func ratio(_ e: any SynthEngine, params: [String: Double]? = nil, slot: Int,
                      cut: Int, smooth: Bool, note: Int32 = -1) -> Float {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        gdsp_debug_set_smoothing(h, smooth ? 1 : 0)
        // Every hit plays bank seed 0: the sweep measures smoothing on one
        // sound, not the per-hit noise (A8; the k values were set on it).
        gdsp_debug_pin_seed(h, 0)
        var s = StreamedEngines.setup(engine: e, params: params ?? e.defaultParams,
                                      drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = gdspRowTags(e.streamKind)
        var out: [Float] = []
        var triggers: [Int] = []
        var next = 0
        for b in 0..<(3 * 44100 / 512) {
            let start = b * 512
            offsets[slot] = sin(2 * .pi * 4 * Double(start) / 44100)
            var ev: [GDSPEvent] = []
            if next < start + 512 {
                ev.append(GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: Int32(next - start),
                                    noteIndex: note, velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0))
                triggers.append(next)
                next += 11025
            }
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), ob.baseAddress,
                                Int32(GDSP_SYNTH_SLOTS), tags, nil, 512)
                }
            }
            out += Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        }
        precondition(out.allSatisfy { $0.isFinite })
        var worst: Float = 0
        let bounds = triggers + [out.count]
        for i in 0..<triggers.count where bounds[i] + cut < bounds[i + 1] {
            worst = max(worst, maxCurvatureSpikeRatio(Array(out[(bounds[i] + cut)..<bounds[i + 1]])))
        }
        return worst
    }
}

/// "Smoothing is wired" harness. One hit on track 0 in 32-frame blocks,
/// with `slot`'s offset stepping between +0.6 and -0.6 at every block
/// boundary from block 1 on, rendered with smoothing on (shipped) and off
/// (mutant). A slot whose consumer reads the smoothed value ramps across
/// each block, so the two renders differ after the first step; a consumer
/// that reads `live[]` instead gives identical renders. Unlike the
/// curvature metric this works on noise-dominated engines too.
enum StreamedSmoothing {
    static let block = 32

    /// Max |shipped - mutant| before the first step (must be 0) and after it.
    static func difference(_ e: any SynthEngine, slot: Int, note: Int32 = -1,
                           params: [String: Double]? = nil) -> (before: Float, after: Float) {
        difference(e, slot: slot, note: note, setup: setup(e, params: params))
    }

    /// The calibrated setup `render` publishes: calibration is the slow part,
    /// so a test whose params do not depend on the slot computes it once.
    static func setup(_ e: any SynthEngine, params: [String: Double]? = nil) -> GDSPTrackSetup {
        StreamedEngines.setup(engine: e, params: params ?? e.defaultParams, drift: 0, trackName: "kick")
    }

    static func difference(_ e: any SynthEngine, slot: Int, note: Int32 = -1,
                           setup: GDSPTrackSetup) -> (before: Float, after: Float) {
        let on = render(e, slot: slot, note: note, smooth: true, setup: setup)
        let off = render(e, slot: slot, note: note, smooth: false, setup: setup)
        var before: Float = 0, after: Float = 0
        for i in on.indices {
            let d = abs(on[i] - off[i])
            if i < block { before = max(before, d) } else { after = max(after, d) }
        }
        return (before, after)
    }

    static func render(_ e: any SynthEngine, slot: Int, note: Int32, smooth: Bool,
                       params: [String: Double]? = nil) -> [Float] {
        render(e, slot: slot, note: note, smooth: smooth, setup: setup(e, params: params))
    }

    static func render(_ e: any SynthEngine, slot: Int, note: Int32, smooth: Bool,
                       setup: GDSPTrackSetup) -> [Float] {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        gdsp_debug_set_smoothing(h, smooth ? 1 : 0)
        // Every hit plays bank seed 0: the sweep measures smoothing on one
        // sound, not the per-hit noise (A8; the k values were set on it).
        gdsp_debug_pin_seed(h, 0)
        var s = setup
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = gdspRowTags(e.streamKind)
        var out: [Float] = []
        let length = e.isTonal ? 44100 : 22050
        for b in 0..<((length + block - 1) / block) {
            offsets[slot] = b == 0 ? 0 : (b % 2 == 1 ? 0.6 : -0.6)
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: note,
                                         velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)] : []
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), ob.baseAddress,
                                Int32(GDSP_SYNTH_SLOTS), tags, nil, Int32(block))
                }
            }
            out += Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: block))
        }
        return out
    }
}

/// `gdsp_render` offset-row tags (ruling J): every track's row tagged for
/// `engine`, GDSP_MAX_TRACKS entries.
func gdspRowTags(_ engine: Int32) -> [Int32] {
    [Int32](repeating: engine, count: Int(GDSP_MAX_TRACKS))
}

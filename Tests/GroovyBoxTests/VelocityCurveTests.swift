import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// The decibel-linear velocity curve (`gdsp::velocityGain`, applied once per
/// hit in `handleTrigger`): 0 dB at 127, -12 dB at 64, -24 dB at 1, silent
/// at 0. Full velocity is exactly 1.0, so full-velocity sessions render
/// bit-identically (`VelocityIdentityTests`).
@Suite("Velocity curve")
struct VelocityCurveTests {
    static func db(_ g: Float) -> Float { 20 * log10(g) }

    @Test("curve points: 0, -12 and -24 dB, silent at 0, monotonic")
    func curvePoints() {
        #expect(gdsp_velocity_gain(1.0).bitPattern == Float(1).bitPattern)
        #expect(gdsp_velocity_gain(1.5).bitPattern == Float(1).bitPattern)
        #expect(gdsp_velocity_gain(0) == 0)
        #expect(gdsp_velocity_gain(-0.5) == 0)
        #expect(abs(Self.db(gdsp_velocity_gain(Float(64) / 127)) - (-12)) < 0.1)
        #expect(abs(Self.db(gdsp_velocity_gain(Float(1) / 127)) - (-24)) < 0.1)
        var last: Float = 0
        for n in 1...127 {
            let g = gdsp_velocity_gain(Float(n) / 127)
            #expect(g > last, "not increasing at \(n)")
            last = g
        }
    }

    @Test("a rendered hit follows the curve")
    func renderedHitGain() {
        func peak(_ velocity: Float) -> Float {
            let pool = StreamingVoicePoolTests.Pool()
            var s = StreamingVoicePoolTests.setup(StreamingVoicePoolTests.sineBurst)
            gdsp_publish_track(pool.h, 0, &s)
            var t = StreamingVoicePoolTests.trigger(); t.velocity = velocity
            return pool.render([t]).l.map { abs($0) }.max() ?? 0
        }
        let full = peak(1.0)
        #expect(full > 0)
        #expect(abs(Self.db(peak(Float(64) / 127) / full) - (-12)) < 0.1)
        #expect(abs(Self.db(peak(Float(1) / 127) / full) - (-24)) < 0.1)
        // Velocity 1 plays the hit at its calibrated level: the offline
        // hit with the setup's gain (the pool path == render_hit).
        let s = StreamingVoicePoolTests.setup(StreamingVoicePoolTests.sineBurst)
        var p = s.base
        var hit = [Float](repeating: 0, count: 44100)
        hit.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(Int32(GDSP_ENGINE_WAVEGUIDE), &p, StreamingVoicePoolTests.noteHz(s, 9),
                                StreamingVoicePoolTests.gain(s, 9), StreamedEngines.calibrationSeed,
                                44100, b.baseAddress!, 44100)
        }
        // `peak` renders one 512-frame block.
        let hitPeak = hit.prefix(512).map { abs($0) }.max() ?? 0
        #expect(hitPeak > 0)
        #expect(abs(Self.db(full / hitPeak)) < 0.1, "velocity 1 vs the offline hit: \(Self.db(full / hitPeak)) dB")
    }
}

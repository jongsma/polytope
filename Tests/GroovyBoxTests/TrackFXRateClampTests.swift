import Foundation
import Testing
import GroovyDSP

/// Post-migration clean-up B, quirk 6: the track FX clamp their sample
/// rate through the shared `clampRate` (`DSPCore.h`), not a copy of it.
@Suite("Track FX rate clamp")
struct TrackFXRateClampTests {
    /// Input rate, expected clamped rate (`clampRate`: <= 0 is 44100,
    /// above the cap clamps).
    static let rates: [(Int32, Int32)] = [
        (-1, 44100), (0, 44100), (44100, 44100), (48000, 48000),
        (96000, 96000), (96001, 96001), (192000, 192000), (192001, 192000), (400000, 192000),
    ]

    @Test("TrackFX.cpp has no clamp of its own")
    func noInlineClamp() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/GroovyDSP/TrackFX.cpp")
        let text = try String(contentsOf: source, encoding: .utf8)
        #expect(!text.contains("kMaxSampleRate"), "TrackFX.cpp clamps its rate itself (kMaxSampleRate) instead of calling clampRate")
        #expect(text.contains("clampRate(sampleRate)"))
    }

    @Test("the track FX clamp their rate as clampRate does", arguments: rates)
    func clampsAsClampRate(rate: Int32, expected: Int32) {
        let fx = gdsp_fx_create(rate)
        defer { gdsp_fx_destroy(fx) }
        #expect(gdsp_fx_stutter_capacity(fx) == 4 * expected)
    }
}

import Testing
import Foundation
@testable import GroovyBox

/// Bit-identity guard for the audit clean-up (section C of the small-cleanups
/// design). Each case exports a fixed pattern through the app's offline path
/// and hashes the raw Float bit patterns (FNV-1a 64, `FMBitIdentityTests.fnv`)
/// against constants recorded on the base commit `e0da6d7`, before any
/// clean-up change. A deliberate sound change must re-record them (run the
/// suite, copy the printed hashes). The hashes also depend on the platform
/// libm, so an OS or toolchain update can move them with no code change:
/// re-check fidelity, then re-record, as for `FMBitIdentityTests`.
/// Re-recorded for the velocity curve (velocity editing item); full-velocity identity is `VelocityIdentityTests`.
///
/// The mix hashes read `Preferences.shared.safetyClipCeiling`
/// (ExportSnapshot.swift:141). No test writes it, so the results stay
/// deterministic.
@Suite("Cleanup render identity")
@MainActor
struct CleanupRenderIdentityTests {
    /// A fixed hit list on every track. `SequencerPattern()` is blank and the
    /// app ships no default preset, so a blank pattern would render silence.
    static func guardPattern() -> SequencerPattern {
        var p = SequencerPattern()
        p.bpm = 120
        func set(_ name: String, _ hits: [(Int, Float)], notes: [Int: String] = [:]) {
            guard let i = p.trackIndex(for: name) else { return }
            for (step, vel) in hits {
                p.tracks[i].steps[step] = true
                p.tracks[i].velocities[step] = vel
            }
            for (step, note) in notes { p.tracks[i].notes[step] = note }
        }
        set("kick", [(0, 1.0), (4, 0.8), (8, 0.9), (12, 0.7)])
        set("snare", [(4, 0.9), (12, 1.0)])
        set("hihat", stride(from: 0, to: 16, by: 2).enumerated().map { ($1, $0 % 2 == 0 ? 0.6 : 0.8) })
        set("openhat", [(6, 0.7), (14, 0.7)])
        set("clap", [(12, 0.8)])
        set("bass", [(0, 1.0), (3, 0.7), (8, 0.9), (11, 0.6)],
            notes: [0: "C2", 3: "C2", 8: "G2", 11: "G2"])
        return p
    }

    static func hash(_ buffers: [StereoBuffer]) -> UInt64 {
        FMBitIdentityTests.fnv(buffers.flatMap { $0.left + $0.right })
    }

    static func check(_ name: String, _ buffers: [StereoBuffer], _ expected: UInt64) {
        let h = hash(buffers)
        let total = buffers.reduce(0) { $0 + $1.left.count + $1.right.count }
        #expect(h == expected, "\(name): got 0x\(String(h, radix: 16)) (\(total) samples)")
    }

    static func expectAudible(_ name: String, _ buffers: [StereoBuffer]) {
        for b in buffers {
            let peak = (b.left + b.right).reduce(Float(0)) { max($0, abs($1)) }
            #expect(peak > 1e-3, "\(name) \(b.name) is silent")
        }
    }

    static func filtered(_ engine: SequencerEngine) {
        var s = engine.patternView.trackFX("snare")
        s.filterOn = true; s.filterModel = 0; s.filterType = 0
        s.filterFreq = 300; s.filterRes = 0.707
        engine.patternView.setTrackFX("snare", s)
        var k = engine.patternView.trackFX("kick")
        k.filterOn = true; k.filterModel = 1; k.filterSlope = 1; k.filterType = 0
        k.filterFreq = 800; k.filterRes = 12; k.filterDrive = 0.3
        engine.patternView.setTrackFX("kick", k)
    }

    static func render(output: OfflineRender.Output, lfos: [LFO] = [],
                       configure: (SequencerEngine) -> Void = { _ in }) -> [StereoBuffer] {
        let pattern = guardPattern()
        return ExportTestSupport.render(pattern: pattern, trackIndices: Array(pattern.tracks.indices),
                                        steps: 16, lfos: lfos, dry: false, tail: .ringOut,
                                        output: output, configure: configure)
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func defaultMix() {
        let b = Self.render(output: .mix)
        Self.expectAudible("default mix", b)
        Self.check("default mix", b, 0x48e4_d412_ac9f_2f95)
        HashPin.expectLegacyDifference("CleanupRenderIdentityTests.defaultMix", new: b, oldHash: 0xd372_4424_5a0a_8a81,
                                       legacy: HashPin.legacy { Self.render(output: .mix) })
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func defaultStems() {
        let b = Self.render(output: .stems)
        Self.expectAudible("default stems", b)
        Self.check("default stems", b, 0x3600_1ef8_3697_19a5)
        HashPin.expectLegacyDifference("CleanupRenderIdentityTests.defaultStems", new: b, oldHash: 0xa65d_f5c8_e81a_0c61,
                                       legacy: HashPin.legacy { Self.render(output: .stems) })
    }

    /// Re-recorded for the ladder drift (filter follow-ups C5: kick on LADDER).
    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func steadyFilter() {
        let b = Self.render(output: .mix, configure: Self.filtered)
        Self.expectAudible("steady filter", b)
        Self.check("steady filter", b, 0xa957_21aa_e123_0e2e)
        HashPin.expectLegacyDifference("CleanupRenderIdentityTests.steadyFilter", new: b, oldHash: 0x1658_b599_22e4_485d,
                                       legacy: HashPin.legacy { Self.render(output: .mix, configure: Self.filtered) })
    }

    /// RING OUT with FREQ LFOs on kick and snare. Re-recorded for C1 (RING
    /// OUT primes with block-0 modulation): block 0 no longer ramps from the
    /// unmodulated cutoff. Re-recorded for the ladder drift (C5: kick on LADDER).
    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func lfoFilter() throws {
        let pattern = Self.guardPattern()
        let snare = try #require(pattern.trackIndex(for: "snare"))
        let kick = try #require(pattern.trackIndex(for: "kick"))
        var lfo = LFO(enabled: true, rateHz: 1, shape: .sine)
        lfo.rateMode = .sync
        lfo.division = .quarter
        lfo.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: snare, kind: .filterFreq), amount: 0.5),
            LFOBinding(target: LFOTarget(trackIndex: kick, kind: .filterFreq), amount: 0.5),
        ]
        let b = Self.render(output: .mix, lfos: [lfo], configure: Self.filtered)
        Self.expectAudible("lfo filter", b)
        Self.check("lfo filter", b, 0x9b5c_df7d_baa3_5f56)
        HashPin.expectLegacyDifference("CleanupRenderIdentityTests.lfoFilter", new: b, oldHash: 0x81a4_796c_ed8a_c475, legacy: HashPin.legacy {
            Self.render(output: .mix, lfos: [lfo], configure: Self.filtered)
        })
    }

    /// The filtered setup reaches the tracks: kick and snare stems change,
    /// the hihat (never filtered) stays bit-equal, and the LFO moves the
    /// filtered snare against the steady filter.
    @Test func filterReachesTracks() throws {
        let pattern = Self.guardPattern()
        let snare = try #require(pattern.trackIndex(for: "snare"))
        let kick = try #require(pattern.trackIndex(for: "kick"))
        func stem(_ bufs: [StereoBuffer], _ name: String) throws -> UInt64 {
            let b = try #require(bufs.first { $0.name == name })
            return FMBitIdentityTests.fnv(b.left + b.right)
        }
        let plain = Self.render(output: .stems)
        let steady = Self.render(output: .stems, configure: Self.filtered)
        #expect(try stem(plain, "kick") != stem(steady, "kick"))
        #expect(try stem(plain, "snare") != stem(steady, "snare"))
        #expect(try stem(plain, "hihat") == stem(steady, "hihat"))
        var lfo = LFO(enabled: true, rateHz: 1, shape: .sine)
        lfo.rateMode = .sync
        lfo.division = .quarter
        lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: snare, kind: .filterFreq), amount: 0.5),
                        LFOBinding(target: LFOTarget(trackIndex: kick, kind: .filterFreq), amount: 0.5)]
        let modulated = Self.render(output: .stems, lfos: [lfo], configure: Self.filtered)
        #expect(try stem(steady, "snare") != stem(modulated, "snare"))
    }
}

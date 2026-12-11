import Testing
import Foundation
@testable import GroovyBox

/// Full-velocity bit-identity guard for velocity editing. Recorded on the
/// base of `item/velocity-editing` (`a478cc1`), before any `Sources/` change
/// of that item. Real sessions hold full velocity (127) on every step, so
/// these renders are the proof that old sessions play bit-identically
/// through the new decibel velocity curve. Never re-record them for this
/// item: if one moves, the curve (or something else) changed the sound of a
/// full-velocity session. Like `CleanupRenderIdentityTests`, the hashes also
/// depend on the platform libm, so an OS or toolchain update can move them
/// with no code change.
@Suite("Velocity identity")
@MainActor
struct VelocityIdentityTests {
    /// Every step of every track at full velocity (`1.0`).
    static func fullVelocity(_ p: SequencerPattern) -> SequencerPattern {
        var p = p
        for i in p.tracks.indices {
            p.tracks[i].velocities = p.tracks[i].velocities.map { _ in 1.0 }
        }
        return p
    }

    /// The fixture really changes: each source pattern holds a velocity
    /// below 1 on a played step, so a guard that skipped `fullVelocity`
    /// would hash a different render.
    static func expectBelowFull(_ name: String, _ p: SequencerPattern) {
        let below = p.tracks.contains { t in
            t.steps.indices.contains { t.steps[$0] && t.velocities[$0] < 1 }
        }
        #expect(below, "\(name): fixture has no velocity below 1")
    }

    static func renderGuard(_ output: OfflineRender.Output) -> [StereoBuffer] {
        let source = CleanupRenderIdentityTests.guardPattern()
        expectBelowFull("guard pattern", source)
        let p = fullVelocity(source)
        return ExportTestSupport.render(pattern: p, trackIndices: Array(p.tracks.indices),
                                        steps: 16, dry: false, tail: .ringOut, output: output)
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func fullVelocityMix() {
        let b = Self.renderGuard(.mix)
        CleanupRenderIdentityTests.expectAudible("full velocity mix", b)
        CleanupRenderIdentityTests.check("full velocity mix", b, 0x40c7_ff0b_3742_2455)
        HashPin.expectLegacyDifference("VelocityIdentityTests.fullVelocityMix", new: b, oldHash: 0xf93f_ad1c_9cff_c049,
                                       legacy: HashPin.legacy { Self.renderGuard(.mix) })
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func fullVelocityStems() {
        let b = Self.renderGuard(.stems)
        CleanupRenderIdentityTests.expectAudible("full velocity stems", b)
        CleanupRenderIdentityTests.check("full velocity stems", b, 0x30c3_a38b_61bf_054d)
        HashPin.expectLegacyDifference("VelocityIdentityTests.fullVelocityStems", new: b, oldHash: 0xe2c7_379d_8bbe_2a29,
                                       legacy: HashPin.legacy { Self.renderGuard(.stems) })
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func oldSessionFullVelocityMix() throws {
        let source = try TrackLengthIdentityTests.loadedPattern(TrackLengthIdentityTests.old32())
        Self.expectBelowFull("old32", source)
        let p = Self.fullVelocity(source)
        #expect(p.masterLength == 32)
        let b = ExportTestSupport.render(pattern: p, trackIndices: Array(p.tracks.indices),
                                         steps: 32, dry: false, tail: .ringOut, output: .mix)
        CleanupRenderIdentityTests.expectAudible("old session full velocity mix", b)
        CleanupRenderIdentityTests.check("old session full velocity mix", b, 0x7e35_3fe3_73d4_b305)
        HashPin.expectLegacyDifference("VelocityIdentityTests.oldSessionFullVelocityMix", new: b,
                                       oldHash: 0x3175_a37a_d9bc_7491, legacy: HashPin.legacy {
            ExportTestSupport.render(pattern: p, trackIndices: Array(p.tracks.indices),
                                     steps: 32, dry: false, tail: .ringOut, output: .mix)
        })
    }
}

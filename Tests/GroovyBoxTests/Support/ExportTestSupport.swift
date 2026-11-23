import Foundation
import GroovyDSP
@testable import GroovyBox

/// Export a hand-built pattern through the app's export path:
/// `SequencerEngine.makeExportSnapshot` on a fresh engine, then
/// `OfflineRender.render`. The engine's voice pool holds the setups the
/// publisher publishes for `pattern` (or the given ones), its LFO bank holds
/// `lfos`, and the snapshot plays `pattern` (the snapshot's pattern is
/// replaced, as `OfflineRenderTests` adjusts its choke table). FX come from
/// the engine's UI state (defaults unless `configure` changes them). Main
/// actor: a snapshot with FX reads `Preferences` there.
@MainActor
enum ExportTestSupport {
    static func snapshot(pattern: SequencerPattern, setups: [GDSPTrackSetup]? = nil,
                         lfos: [LFO] = [], dry: Bool,
                         configure: (SequencerEngine) -> Void = { _ in }) -> ExportSnapshot {
        let engine = SequencerEngine()
        if let setups {
            for (t, setup) in setups.enumerated() where t < Int(GDSP_MAX_TRACKS) {
                engine.streaming.publish(track: t, setup: setup)
            }
        } else {
            let publisher = engine.attachSetupPublisher()
            publisher.publishAll(tracks: pattern.tracks, userParams: [:])
            publisher.waitUntilIdle()
        }
        for (i, lfo) in lfos.enumerated() where i < engine.lfos.count {
            engine.lfos[i].copyState(from: lfo)
        }
        configure(engine)
        let snap = engine.makeExportSnapshot(dry: dry)
        snap.pattern = pattern
        return snap
    }

    /// One export of `pattern`: the mix (`output: .mix`) or the stems.
    static func render(pattern: SequencerPattern, trackIndices: [Int], steps: Int = 16,
                       repetitions: Int = 1, setups: [GDSPTrackSetup]? = nil,
                       lfos: [LFO] = [], dry: Bool, tail: ExportTail = .loop,
                       output: OfflineRender.Output = .mix,
                       configure: (SequencerEngine) -> Void = { _ in }) -> [StereoBuffer] {
        let snap = snapshot(pattern: pattern, setups: setups, lfos: lfos, dry: dry,
                            configure: configure)
        return OfflineRender.render(snap, trackIndices: trackIndices, steps: steps,
                                    repetitions: repetitions, tail: tail, output: output)
    }

    /// The mix of one export.
    static func mix(pattern: SequencerPattern, trackIndices: [Int], steps: Int = 16,
                    repetitions: Int = 1, setups: [GDSPTrackSetup]? = nil,
                    lfos: [LFO] = [], dry: Bool, tail: ExportTail = .loop,
                    configure: (SequencerEngine) -> Void = { _ in }) -> StereoBuffer {
        render(pattern: pattern, trackIndices: trackIndices, steps: steps,
               repetitions: repetitions, setups: setups, lfos: lfos, dry: dry, tail: tail,
               output: .mix, configure: configure)[0]
    }
}

extension LFO {
    /// Test support: take `other`'s config (one publish) and running state.
    /// `SequencerEngine.lfos` is a `let` (plan review 6), so tests copy an
    /// LFO into the engine's instead of replacing it.
    func copyState(from other: LFO) {
        batch {
            enabled = other.enabled
            rateHz = other.rateHz
            shape = other.shape
            bindings = other.bindings
            rateMode = other.rateMode
            division = other.division
            phaseOffset = other.phaseOffset
            polarity = other.polarity
            reseedSampleHold(other.sampleHoldSeed)
        }
        phase = other.phase
        sampleHoldValue = other.sampleHoldValue
        lastGridCycles = other.lastGridCycles
        appliedSampleHoldSeed = other.appliedSampleHoldSeed
        sampleHoldRng = other.sampleHoldRng
    }
}

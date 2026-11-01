import Foundation
import GroovyDSP

/// What an export does after the pattern: LOOP warms up until the loop's
/// tails reach their steady state and records the next pass, so the file
/// loops seamlessly; RING OUT starts from
/// silence and keeps going until the delay and reverb tails have died away.
enum ExportTail: String, CaseIterable, Sendable {
    case loop, ringOut

    var displayName: String {
        switch self {
        case .loop: return "LOOP"
        case .ringOut: return "RING OUT"
        }
    }
}

/// Private, fresh DSP state for one export, built on the UI thread from the
/// live settings (`SequencerEngine.makeExportSnapshot`). It holds exactly
/// what the by-value `sequencerRender` needs, as new instances: never the
/// live engine's processors, filter bank, master chain or LFOs, so an
/// export runs off the audio thread without sharing mutable state with the
/// live callback, and playback is never paused or reset.
///
/// Single use: a render consumes its DSP state (delay and reverb lines,
/// filter memory, stutter captures, compressor envelopes, LFO phases), so
/// build a new snapshot for every export.
final class ExportSnapshot {
    /// `PatternView.pending`, with groove samples computed at the live step
    /// length (`SequencerPosition.stepSamples(bpm:)`), as a publish does.
    var pattern: SequencerPattern
    /// Each track's calibrated streamed setup (`streaming.lastSetups`).
    let setups: [GDSPTrackSetup]
    /// Choke target per track, the table the live callback uses.
    var chokeTargets: [Int]
    /// Per-track filter / crush / stutter from the UI state, lane bypass
    /// applied (`FXState.bypassed()`).
    var trackFX: [FXState]
    /// Fresh delays: type and params from the UI state, send open unless
    /// the lane is bypassed, gate settled.
    var trackDelays: [DelayProcessor]
    /// Fresh reverbs, configured as the delays.
    var trackReverbs: [ReverbProcessor]
    /// The master's filter / crush / stutter from the UI state, master
    /// bypass applied.
    var masterFX: FXState
    /// A fresh master bus with the live chain's effects, params and bypass.
    let masterBusChain: MasterBusChain
    /// A fresh filter bank, primed to `trackFX` / `masterFX`.
    let filterBank: FilterBank
    /// Copies of the live LFOs: config plus the running phase and
    /// sample-and-hold value; synced ones reset as at Play.
    let lfos: [LFO]
    /// BYPASS FX: every FX off, delays and reverbs off, empty master bus.
    let dry: Bool

    init(pattern: SequencerPattern, setups: [GDSPTrackSetup], chokeTargets: [Int],
         trackFX: [FXState], trackDelays: [DelayProcessor], trackReverbs: [ReverbProcessor],
         masterFX: FXState, masterBusChain: MasterBusChain, filterBank: FilterBank,
         lfos: [LFO], dry: Bool) {
        self.pattern = pattern
        self.setups = setups
        self.chokeTargets = chokeTargets
        self.trackFX = trackFX
        self.trackDelays = trackDelays
        self.trackReverbs = trackReverbs
        self.masterFX = masterFX
        self.masterBusChain = masterBusChain
        self.filterBank = filterBank
        self.lfos = lfos
        self.dry = dry
    }
}

extension LFO {
    /// A new LFO with this one's config and running state. The running
    /// fields (written by the audio thread) are read once each. A synced
    /// LFO starts on the bar, as `SequencerEngine.resetSyncedLFOPhases`
    /// does at Play; a free one keeps its live phase and held value.
    /// `lastGridCycles` (an optional the audio thread writes) is never
    /// read: only synced LFOs use it, and they start at 0; a free copy
    /// gets `nil`.
    func exportCopy() -> LFO {
        let phase = self.phase
        let held = self.sampleHoldValue
        let copy = LFO(enabled: enabled, rateHz: rateHz, shape: shape,
                       phase: phase, sampleHoldValue: held)
        copy.bindings = bindings
        copy.rateMode = rateMode
        copy.division = division
        copy.phaseOffset = phaseOffset
        copy.polarity = polarity
        copy.lastGridCycles = nil
        if copy.rateMode == .sync {
            copy.phase = 0
            copy.lastGridCycles = 0
        }
        return copy
    }
}

extension SequencerEngine {
    /// Build the private DSP state for one export from the live UI
    /// settings, the way `applyTrackFX` / `setMasterFX` turn UI state into
    /// engine state (lane and master bypass included). Reads no
    /// audio-thread-owned FX state, so it never forces a copy-on-write on
    /// the audio thread. `dry` (BYPASS FX): all FX off and an empty master
    /// bus. UI thread only.
    func makeExportSnapshot(dry: Bool) -> ExportSnapshot {
        var pattern = patternView.pending
        pattern.recomputeGrooveSamples(stepSamples: SequencerPosition.stepSamples(bpm: pattern.bpm))

        var fx: [FXState] = []
        var delays: [DelayProcessor] = []
        var reverbs: [ReverbProcessor] = []
        for index in Const.tracks.indices {
            let delay = DelayProcessor()
            let reverb = ReverbProcessor()
            if dry {
                fx.append(FXState())
            } else {
                let ui = patternView.trackFX(Const.tracks[index])
                let open = !isLaneBypassed(index: index)
                fx.append(gatedTrackFX(index: index, ui.toFXState()))
                delay.configure(type: Int(ui.delayType), params: ui.delayParams(bpm: patternView.bpm),
                                sendOpen: open)
                reverb.configure(type: Int(ui.reverbType), params: ui.reverbParams, sendOpen: open)
            }
            delay.sendGate.settle()
            reverb.sendGate.settle()
            delays.append(delay)
            reverbs.append(reverb)
        }

        let master = dry
            ? FXState()
            : gatedMasterFX(patternView.trackFX(PatternView.masterFXKey).toFXState())

        let chain: MasterBusChain
        if dry {
            chain = MasterBusChain()
        } else {
            let ceiling = MainActor.assumeIsolated { Preferences.shared.safetyClipCeiling }
            chain = makeMasterBusChain(preferenceLimiterCeiling: ceiling)
        }

        let bank = FilterBank(sampleRate: Const.sampleRate)
        for i in fx.indices {
            bank.prime(channel: i, params: FXProcessor.filterParams(state: fx[i], modulation: nil))
        }
        bank.prime(channel: FilterBank.masterChannel,
                   params: FXProcessor.filterParams(state: master, modulation: nil))

        return ExportSnapshot(
            pattern: pattern,
            setups: streaming.lastSetups,
            chokeTargets: chokeTargets,
            trackFX: fx,
            trackDelays: delays,
            trackReverbs: reverbs,
            masterFX: master,
            masterBusChain: chain,
            filterBank: bank,
            lfos: lfos.map { $0.exportCopy() },
            dry: dry
        )
    }
}

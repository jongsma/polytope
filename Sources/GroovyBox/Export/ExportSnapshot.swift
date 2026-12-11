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
///
/// `@unchecked Sendable`: owned by exactly one render; the caller never
/// touches it after handing it over (`BackgroundExport.run`).
final class ExportSnapshot: @unchecked Sendable {
    /// `PatternView.pending`, with groove samples computed at the live step
    /// length (`SequencerPosition.stepSamples(bpm:)`), as a publish does.
    /// An export renders the selected pattern and never switches: the
    /// queue is dropped (`queuedPattern = -1`, R13). It carries the song
    /// (rows, LOOP, mode) and the whole bank, so a song export
    /// (`OfflineRender.renderSong`) renders from the same copy.
    var pattern: SequencerPattern
    /// Each track's calibrated streamed setup (`streaming.lastSetups`).
    let setups: [GDSPTrackSetup]
    /// A fresh track-FX chain: per-track and master filter / crush /
    /// stutter from the UI state, lane and master bypass applied
    /// (`FXState.bypassed()`), adopted; its filter channels primed.
    /// `referenceMode` copied from the engine (tests). Its track lanes'
    /// delays and reverbs (`fxChain.delays`, `fxChain.reverbs`): type and
    /// params from the UI state, send open unless the lane is bypassed,
    /// adopted, gate settled.
    let fxChain: TrackFXChain
    /// The track lanes' adopted controls.
    var trackFX: [FXControls] { fxChain.trackControls }
    /// The master lane's adopted controls.
    var masterFX: FXControls { fxChain.controls(lane: TrackFXChain.masterLane) }
    /// A fresh master bus with the live chain's effects, params and bypass,
    /// and its `referenceMode` (tests).
    let masterBusChain: MasterBusChain
    /// The chain's filter bank, primed to `trackFX` / `masterFX`.
    var filterBank: FilterBank { fxChain.filterBank }
    /// Copies of the live LFOs: config plus the running phase and
    /// sample-and-hold value; synced ones reset as at Play.
    let lfos: [LFO]
    /// The trigger envelopes' configs as the live engine published them
    /// (`streaming.lastEnvelopes`), also for `dry`: the export's own voice
    /// pool gets them before its first block, so envelopes render as in
    /// playback.
    let envelopes: [GDSPEnvConfig]
    /// BYPASS FX: every FX off, delays and reverbs off, empty master bus.
    let dry: Bool

    init(pattern: SequencerPattern, setups: [GDSPTrackSetup],
         fxChain: TrackFXChain,
         masterBusChain: MasterBusChain,
         lfos: [LFO], envelopes: [GDSPEnvConfig] = [], dry: Bool) {
        self.pattern = pattern
        self.setups = setups
        self.fxChain = fxChain
        self.masterBusChain = masterBusChain
        self.lfos = lfos
        self.envelopes = envelopes
        self.dry = dry
    }
}

extension LFO {
    /// A new LFO with this one's config and running state. The running
    /// fields (written by the audio thread) are read once each. A synced
    /// LFO starts on the bar, as `SequencerEngine.resetSyncedLFOPhases`
    /// does at Play; a free one keeps its live phase. The sample-and-hold
    /// seed carries over, so the export draws the play's levels from bar 1:
    /// with a non-zero seed the copy's first tick reseeds and replaces the
    /// held value with the seed's first draw (synced or free). Only an LFO
    /// never seeded (seed 0, no Play yet) keeps the copied held value
    /// (`startHeldValue`).
    /// `lastGridCycles` (an optional the audio thread writes) is never
    /// read: only synced LFOs use it, and they start at 0; a free copy
    /// gets `nil`.
    func exportCopy() -> LFO {
        let phase = self.phase
        let held = self.sampleHoldValue
        let copy = LFO(enabled: enabled, rateHz: rateHz, shape: shape,
                       phase: phase, sampleHoldValue: held)
        copy.batch {
            copy.bindings = bindings
            copy.rateMode = rateMode
            copy.division = division
            copy.phaseOffset = phaseOffset
            copy.polarity = polarity
            // The play's S&H seed: the copy's first tick adopts it and
            // replays the play's draws from its start (seed 0: no reseed,
            // the copied held value stays).
            copy.reseedSampleHold(sampleHoldSeed)
        }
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
        // The selected pattern plays from the start; a queued switch is
        // live playback's, never the export's (R13). The song comes along
        // with the copy (a song export renders it from row 00), and the
        // LFO copies keep the play's sample-and-hold seed.
        pattern.queuedPattern = -1
        pattern.preparePublished(stepSamples: SequencerPosition.stepSamples(bpm: pattern.bpm))

        let fx: [FXControls] = Const.tracks.indices.map { index in
            dry ? .defaults
                : gatedTrackFX(index: index, patternView.trackFX(Const.tracks[index]).fxControls)
        }

        let master = dry
            ? FXControls.defaults
            : gatedMasterFX(patternView.trackFX(PatternView.masterFXKey).fxControls)

        let chain: MasterBusChain
        if dry {
            chain = MasterBusChain()
            chain.referenceMode = masterBusChain.referenceMode || chain.referenceMode
        } else {
            let ceiling = MainActor.assumeIsolated { Preferences.shared.safetyClipCeiling }
            chain = makeMasterBusChain(preferenceLimiterCeiling: ceiling)
            // The live chain's mode (tests; FX to C++ item 4), before the
            // adoption so both sides adopt in it. A chain created under the
            // DEBUG legacy seam starts in reference mode and keeps it.
            chain.referenceMode = masterBusChain.referenceMode || chain.referenceMode
            // Adopt now (nothing renders this chain yet), so the export
            // starts with its params and bypass applied.
            chain.adoptPending()
        }

        // A fresh chain of its own: an export never touches the live
        // lanes' crush hold or stutter capture. Nothing renders it yet, so
        // adopting here is quiescent.
        let fxChain = TrackFXChain(sampleRate: Const.sampleRate)
        for i in fx.indices { fxChain.adopt(lane: i, fx[i]) }
        fxChain.adopt(lane: TrackFXChain.masterLane, master)
        let bank = fxChain.filterBank
        for i in fx.indices {
            bank.prime(channel: i, params: FXProcessor.filterParams(controls: fx[i], modulation: nil))
        }
        bank.prime(channel: FilterBank.masterChannel,
                   params: FXProcessor.filterParams(controls: master, modulation: nil))
        // Reference mode before the delays and reverbs are configured, so
        // a reference chain's Swift delays and reverbs get every configure
        // too (item 2 ruling 9).
        fxChain.referenceMode = fxReferenceForTesting
        // The lanes' own delays and reverbs (fresh units and gates; the
        // live lanes are never touched). Adopt before anything reads them
        // (RING OUT reads `longestDelaySamples` and `predelaySamples`);
        // nothing renders this chain yet.
        for (index, delay) in fxChain.delays.enumerated() where index < Const.tracks.count {
            if !dry {
                let ui = patternView.trackFX(Const.tracks[index])
                delay.configure(type: Int(ui.delayType), params: ui.delayParams(bpm: patternView.bpm),
                                sendOpen: !isLaneBypassed(index: index))
                delay.adoptPending()
            }
            delay.settle()
        }
        for (index, reverb) in fxChain.reverbs.enumerated() where index < Const.tracks.count {
            if !dry {
                let ui = patternView.trackFX(Const.tracks[index])
                reverb.configure(type: Int(ui.reverbType), params: ui.reverbParams,
                                 sendOpen: !isLaneBypassed(index: index))
                reverb.adoptPending()
            }
            reverb.settle()
        }

        return ExportSnapshot(
            pattern: pattern,
            setups: streaming.lastSetups,
            fxChain: fxChain,
            masterBusChain: chain,
            lfos: lfos.map { $0.exportCopy() },
            envelopes: streaming.lastEnvelopes,
            dry: dry
        )
    }
}

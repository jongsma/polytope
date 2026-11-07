import Foundation

/// Whether a modulation source can fire, and the switch-on that comes
/// with its first binding (0.9.1). The views only read these: the LFO
/// panel's ON / OFF pill, the bindings list's hint and dimming, and the
/// halo style all follow `canFire`. UI thread only; nothing here touches
/// the audio side beyond the sources' own publishes.
enum ModSourceStatus {
    /// Hint over the bindings of an LFO that is off.
    static let lfoOffHint = "LFO is off"
    /// Hint over the bindings of an envelope that has no trigger.
    static let envelopeNoTriggerHint = "No trigger: this envelope never fires"

    /// True when the LFO runs (its switch is on).
    static func canFire(_ lfo: LFO) -> Bool { lfo.enabled }

    /// True when the envelope has something to start it: a TRIGGER track,
    /// or selected hits with a non-empty selection (`isActive`).
    static func canFire(_ envelope: TriggerEnvelope) -> Bool { envelope.isActive }

    /// `canFire` of `source` in `engine`; false for a source that does not exist.
    @MainActor
    static func canFire(_ source: ModSource, in engine: SequencerEngine) -> Bool {
        guard engine.hasSource(source) else { return false }
        switch source {
        case .lfo(let i): return canFire(engine.lfos[i])
        case .env(let i): return canFire(engine.envelopes[i])
        }
    }

    /// The one-line hint over a source's bindings, nil when it can fire.
    static func hint(for source: ModSource, canFire: Bool) -> String? {
        guard !canFire else { return nil }
        switch source {
        case .lfo: return lfoOffHint
        case .env: return envelopeNoTriggerHint
        }
    }

    /// True when the bindings list is drawn dimmed with the hint: the
    /// source cannot fire and has bindings to dim.
    static func dimsBindings(canFire: Bool, bindingCount: Int) -> Bool {
        !canFire && bindingCount > 0
    }

    /// True when the routing sidebar tints the source's status text
    /// ("off", "no trigger", "0 hits") in the warning colour (`Color.pink`,
    /// the over-unity readout's): it has bindings that cannot fire.
    static func sidebarWarns(canFire: Bool, bindingCount: Int) -> Bool {
        !canFire && bindingCount > 0
    }

    /// The LFO panel's on / off pill text.
    static func switchLabel(isOn: Bool) -> String { isOn ? "ON" : "OFF" }

    /// Called when `source` gets its first binding (it had none before),
    /// on track `trackIndex`: an LFO that is off switches on, and an
    /// envelope with TRIGGER None gets that track as its TRIGGER. An
    /// envelope on Selected hits keeps its source. Not undoable, like
    /// every modulation edit. Call inside `engine.modBatch` with the
    /// binding itself, so both arrive in one publish.
    @MainActor
    static func switchOnForFirstBinding(_ source: ModSource, trackIndex: Int, in engine: SequencerEngine) {
        guard engine.hasSource(source) else { return }
        switch source {
        case .lfo(let i):
            if !engine.lfos[i].enabled { engine.lfos[i].enabled = true }
        case .env(let i):
            let env = engine.envelopes[i]
            guard env.source == .none, (0..<Const.tracks.count).contains(trackIndex) else { return }
            env.source = .track(trackIndex)
        }
    }
}

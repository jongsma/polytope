import Foundation
import GroovyDSP

/// One of the four global trigger envelopes (ENV 1-4, modulation slice G).
///
/// Each envelope is started by the hits of one track (`source` `.track`,
/// read as `trigger`), by a stored selection of hits on any track
/// (`.selectedHits`, `selectedHits`), or by nothing (`.none`), and runs
/// attack, decay and sustain for `gateSteps` steps, then releases. Its output (0...1, scaled by the hit's velocity)
/// moves the knobs in `bindings` by each binding's signed amount.
///
/// The audio thread never reads this class: every write publishes a plain
/// `GDSPEnvConfig` to the C++ envelope bank through `onChange` (set by
/// `SequencerEngine` to `publishEnvelopes()`), so it needs no hand-off
/// buffer and no warm-up list (plan ruling 14). `batch` defers a group of
/// writes to one publish. UI thread only.
/// How many of an envelope's custom hits fire on one track
/// (`TriggerEnvelope.playableHitsPerTrack`).
struct EnvelopeTrackHits: Equatable, Sendable {
    /// Index into `Const.tracks`.
    let track: Int
    let count: Int
}

@Observable
final class TriggerEnvelope: @unchecked Sendable {
    /// Maximum bindings per envelope (as an LFO).
    static let maxBindings = 4
    static let attackRange = 0.0...2000
    static let decayRange = 1.0...4000
    static let releaseRange = 1.0...4000
    static let sustainRange = 0.0...1
    static let gateRange = 1...16
    static let curveRange = -1.0...1

    /// What starts the envelope (ruling 8). A `.track` outside
    /// `Const.tracks` becomes `.none`.
    var source: EnvelopeTriggerSource = .none {
        didSet {
            if case .track(let t) = source, !(0..<Const.tracks.count).contains(t) { source = .none }
            publish()
        }
    }

    /// The track whose hits start the envelope (index into `Const.tracks`),
    /// or nil (None, or selected hits). Setting it sets `source` to that
    /// track, or to `.none` for nil.
    var trigger: Int? {
        get {
            if case .track(let t) = source { return t }
            return nil
        }
        set { source = newValue.map { .track($0) } ?? .none }
    }

    /// The hits that start the envelope while `source` is `.selectedHits`;
    /// kept when the source changes. Each hit belongs to a pattern and
    /// fires only while that pattern plays (R5). Entries off the grid (a
    /// pattern outside the bank, a track outside `Const.tracks`, a step
    /// outside `0..<Const.maxSteps`) are dropped. A stored step with no
    /// hit (or past the track's length) fires nothing.
    var selectedHits: Set<EnvelopeHit> = [] {
        didSet {
            let valid = selectedHits.filter(Self.isOnGrid)
            if valid.count != selectedHits.count { selectedHits = valid }
            publish()
        }
    }

    /// True when the envelope can fire: a track source, or selected hits
    /// with a non-empty selection (ruling 9).
    var isActive: Bool {
        switch source {
        case .none: return false
        case .track: return true
        case .selectedHits: return !selectedHits.isEmpty
        }
    }

    static func isOnGrid(_ h: EnvelopeHit) -> Bool {
        (0..<Const.patternCount).contains(h.pattern)
            && (0..<Const.tracks.count).contains(h.track) && (0..<Const.maxSteps).contains(h.step)
    }

    /// The selected hits of pattern `p` (whole-pattern copy).
    func hits(inPattern p: Int) -> Set<EnvelopeHit> {
        selectedHits.filter { $0.pattern == p }
    }

    /// Replace pattern `p`'s selected hits with `hits` (moved into pattern
    /// `p` whatever pattern they carry); other patterns' hits stay. One
    /// publish (whole-pattern paste and clear).
    func replaceHits(inPattern p: Int, with hits: Set<EnvelopeHit>) {
        selectedHits = selectedHits.filter { $0.pattern != p }.union(hits.map { $0.inPattern(p) })
    }

    /// True when the selected hit fires in its own pattern of `pattern`: a
    /// hit within the track's length (the mini step lane dots' predicate).
    static func isPlayable(_ h: EnvelopeHit, in pattern: SequencerPattern) -> Bool {
        guard h.pattern >= 0, h.pattern < pattern.patterns.count else { return false }
        let steps: [Bool], length: Int
        if h.pattern == pattern.selectedPattern {
            guard pattern.tracks.indices.contains(h.track) else { return false }
            steps = pattern.tracks[h.track].steps
            length = pattern.tracks[h.track].length
        } else {
            let rows = pattern.patterns[h.pattern].tracks
            guard rows.indices.contains(h.track) else { return false }
            steps = rows[h.track].steps
            length = rows[h.track].length
        }
        return h.step >= 0 && h.step < length && h.step < steps.count && steps[h.step]
    }

    /// Selected hits of pattern `p` that fire in it (plan review 4).
    func playableHitCount(in patternView: PatternView, pattern p: Int) -> Int {
        selectedHits.filter { $0.pattern == p && Self.isPlayable($0, in: patternView.pending) }.count
    }

    /// Selected hits of pattern `p` that fire in it, counted per track,
    /// tracks in grid order, tracks without one left out (0.9.1 addendum:
    /// "Custom hits: Hihat (1), Open (1)", "Custom: Hihat, Open").
    func playableHitsPerTrack(in pattern: SequencerPattern, pattern p: Int) -> [EnvelopeTrackHits] {
        var counts: [Int: Int] = [:]
        for h in selectedHits where h.pattern == p && Self.isPlayable(h, in: pattern) {
            counts[h.track, default: 0] += 1
        }
        return counts.sorted { $0.key < $1.key }.map { EnvelopeTrackHits(track: $0.key, count: $0.value) }
    }
    /// ATTACK in ms (0...2000).
    var attackMs: Double = 0 {
        didSet { let c = Self.clamp(attackMs, Self.attackRange, fallback: 0); if c != attackMs { attackMs = c }; publish() }
    }
    /// DECAY in ms (1...4000), to the sustain level.
    var decayMs: Double = 200 {
        didSet { let c = Self.clamp(decayMs, Self.decayRange, fallback: 200); if c != decayMs { decayMs = c }; publish() }
    }
    /// SUSTAIN level, 0...1 of the peak.
    var sustain: Double = 0 {
        didSet { let c = Self.clamp(sustain, Self.sustainRange, fallback: 0); if c != sustain { sustain = c }; publish() }
    }
    /// RELEASE in ms (1...4000), to 0, from the end of GATE.
    var releaseMs: Double = 100 {
        didSet { let c = Self.clamp(releaseMs, Self.releaseRange, fallback: 100); if c != releaseMs { releaseMs = c }; publish() }
    }
    /// GATE: steps from the trigger to the release (1...16).
    var gateSteps: Int = 1 {
        didSet {
            let c = min(Self.gateRange.upperBound, max(Self.gateRange.lowerBound, gateSteps))
            if c != gateSteps { gateSteps = c }
            publish()
        }
    }
    /// CURVE of the attack: -1 slow (t^2), 0 linear, +1 fast (1 - (1-t)^2).
    var curve: Double = 0 {
        didSet { let c = Self.clamp(curve, Self.curveRange, fallback: 0); if c != curve { curve = c }; publish() }
    }
    /// Destinations, as an LFO's (`LFOBinding`); UI-enforced cap `maxBindings`.
    var bindings: [LFOBinding] = [] { didSet { publish() } }

    /// Called once per publish (outside `batch`) and once after an outermost
    /// `batch` that wrote anything. UI thread.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var batchDepth = 0
    @ObservationIgnored private var batchDirty = false

    init() {}

    private static func clamp(_ v: Double, _ r: ClosedRange<Double>, fallback: Double) -> Double {
        guard v.isFinite else { return fallback }
        return min(r.upperBound, max(r.lowerBound, v))
    }

    /// Ask for a publish: now, or at the end of the outermost `batch`.
    func publish() {
        if batchDepth > 0 {
            batchDirty = true
            return
        }
        onChange?()
    }

    /// Run `body` with publishing suspended on every envelope in `envs`,
    /// then call the `onChange` of the first envelope written to, once
    /// (`onChange` publishes the whole bank).
    static func batch(_ envs: [TriggerEnvelope], _ body: () -> Void) {
        for e in envs { e.batchDepth += 1 }
        body()
        var first: TriggerEnvelope?
        for e in envs {
            e.batchDepth -= 1
            if e.batchDepth == 0 && e.batchDirty {
                e.batchDirty = false
                if first == nil { first = e }
            }
        }
        first?.onChange?()
    }

    /// The envelope as presets persist it.
    /// `triggerHits` only for `.selectedHits`, `hits` only when the
    /// selection is non-empty, so an envelope without selections encodes
    /// exactly as before (ruling 10).
    var persisted: EnvelopePersistedConfig {
        EnvelopePersistedConfig(trigger: trigger, attackMs: attackMs, decayMs: decayMs,
                                sustain: sustain, releaseMs: releaseMs, gateSteps: gateSteps,
                                curve: curve, bindings: bindings,
                                triggerHits: source == .selectedHits ? true : nil,
                                hits: selectedHits.isEmpty ? nil : selectedHits.sorted())
    }

    /// The config the C++ envelope bank plays: switched-on bindings with a
    /// non-zero amount, at most `GDSP_ENV_ROUTES`. A `.synth` binding with a
    /// resolved slot routes to that slot of the engine it was resolved for;
    /// an unresolved one is inactive (dropped); every other kind is an FX
    /// route on its `ModTarget.index`. TRIGGER None is -1. Selected hits
    /// send trigger -1 and one step mask per pattern and track (ruling 11,
    /// R5); a track source sends zero masks.
    func gdspConfig() -> GDSPEnvConfig {
        var c = GDSPEnvConfig()
        c.trigger = Int32(trigger ?? -1)
        if source == .selectedHits {
            for h in selectedHits where h.track < Int(GDSP_MAX_TRACKS) && h.step < 64
                && h.pattern < Int(GDSP_PATTERNS) {
                c.setStepMask(c.stepMask(pattern: h.pattern, track: h.track) | (UInt64(1) << UInt64(h.step)),
                              pattern: h.pattern, track: h.track)
            }
        }
        c.attackMs = Float(attackMs)
        c.decayMs = Float(decayMs)
        c.sustain = Float(sustain)
        c.releaseMs = Float(releaseMs)
        c.gateSteps = Int32(gateSteps)
        c.curve = Float(curve)
        var routes: [GDSPEnvRoute] = []
        for b in bindings where b.enabled && b.amount != 0 {
            guard routes.count < Int(GDSP_ENV_ROUTES) else { break }
            let t = b.target
            if t.kind == .synth {
                guard t.synthSlot >= 0 else { continue }
                routes.append(GDSPEnvRoute(dest: Int32(GDSP_ENV_DEST_SYNTH), track: Int32(t.trackIndex),
                                           slot: Int32(t.synthSlot), engine: t.synthEngine,
                                           amount: Float(b.amount)))
            } else {
                routes.append(GDSPEnvRoute(dest: Int32(GDSP_ENV_DEST_FX), track: Int32(t.trackIndex),
                                           slot: Int32(t.kind.index), engine: 0,
                                           amount: Float(b.amount)))
            }
        }
        c.routeCount = Int32(routes.count)
        withUnsafeMutableBytes(of: &c.routes) { raw in
            let dst = raw.bindMemory(to: GDSPEnvRoute.self)
            for (i, r) in routes.enumerated() { dst[i] = r }
        }
        return c
    }

    /// Set every field from `c`, publishing once.
    func apply(_ c: EnvelopePersistedConfig) {
        Self.batch([self]) {
            selectedHits = Set(c.hits ?? [])
            if c.triggerHits == true {
                source = .selectedHits
            } else {
                trigger = c.trigger
            }
            attackMs = c.attackMs
            decayMs = c.decayMs
            sustain = c.sustain
            releaseMs = c.releaseMs
            gateSteps = c.gateSteps
            curve = c.curve
            bindings = c.bindings
        }
    }
}

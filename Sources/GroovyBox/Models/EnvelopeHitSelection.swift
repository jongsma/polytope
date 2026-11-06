import Foundation
import GroovyDSP

/// One selectable hit of a trigger envelope: a step of a track (batch
/// feedback 2, selected-hit triggers). Ordered by track, then step.
struct EnvelopeHit: Hashable, Codable, Sendable, Comparable {
    let track: Int
    let step: Int

    static func < (a: EnvelopeHit, b: EnvelopeHit) -> Bool {
        a.track != b.track ? a.track < b.track : a.step < b.step
    }
}

/// What starts a trigger envelope: nothing, every hit of one track, or
/// the envelope's stored selection of hits (`TriggerEnvelope.selectedHits`).
enum EnvelopeTriggerSource: Equatable, Sendable {
    case none
    case track(Int)
    case selectedHits
}

extension GDSPEnvConfig {
    /// True when the config can start: a trigger track or any selected step.
    var hasTrigger: Bool {
        if trigger >= 0 { return true }
        for t in 0..<Int(GDSP_MAX_TRACKS) where stepMask(track: t) != 0 { return true }
        return false
    }

    /// Track `track`'s selected-step mask (bit s: step s); 0 for a bad index.
    func stepMask(track: Int) -> UInt64 {
        guard track >= 0, track < Int(GDSP_MAX_TRACKS) else { return 0 }
        return withUnsafeBytes(of: stepMask) { $0.bindMemory(to: UInt64.self)[track] }
    }

    /// Set track `track`'s selected-step mask (ignored for a bad index).
    mutating func setStepMask(_ mask: UInt64, track: Int) {
        guard track >= 0, track < Int(GDSP_MAX_TRACKS) else { return }
        withUnsafeMutableBytes(of: &stepMask) { $0.bindMemory(to: UInt64.self)[track] = mask }
    }
}

/// The envelope dots of the editor's mini step lane (ruling 19): a step
/// that triggers envelopes through their selected hits shows one dot.
enum MiniLaneEnvelopeDots {
    /// The envelopes (0-based, ascending) in `.selectedHits` whose
    /// selection holds `(track, step)`; empty when the step is not a hit.
    static func envelopes(track: Int, step: Int, envelopes: [TriggerEnvelope], isHit: Bool) -> [Int] {
        guard isHit else { return [] }
        let h = EnvelopeHit(track: track, step: step)
        return envelopes.indices.filter {
            envelopes[$0].source == .selectedHits && envelopes[$0].selectedHits.contains(h)
        }
    }

    /// "ENV 1, ENV 3".
    static func tooltip(_ envs: [Int]) -> String {
        envs.map { "ENV \($0 + 1)" }.joined(separator: ", ")
    }
}

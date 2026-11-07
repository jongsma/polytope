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

/// The envelope markers of the editor's mini step lane (ruling 19, 0.9.1
/// addendum): a step that triggers envelopes through their selected hits
/// shows one bar along its bottom edge.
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

    // The marker (0.9.1 addendum, goal 8): one bar along the bottom edge
    // of the cell, whatever the number of envelopes, in the envelope
    // accent colour (`Color.accentColor`) with a black outline so it
    // shows on a cell of the same colour. It replaces the 5 pt dot,
    // which was too small to see.

    /// Bar height, outline included.
    static let markerHeight: Double = 5
    /// Gap between the bar and the cell's left, right and bottom edges.
    static let markerInset: Double = 2
    /// Width of the black outline.
    static let markerOutline: Double = 1

    /// True when the step shows the marker: it fires at least one
    /// envelope (`envelopes(track:step:envelopes:isHit:)` not empty).
    static func showsMarker(_ envs: [Int]) -> Bool { !envs.isEmpty }

    /// The bar's frame in a cell of `width` x `height` (origin top-left):
    /// the full width less the insets, on the bottom edge.
    static func markerFrame(width: Double, height: Double) -> CGRect {
        CGRect(x: markerInset, y: max(0, height - markerInset - markerHeight),
               width: max(0, width - 2 * markerInset), height: min(markerHeight, height))
    }
}

import Foundation
import GroovyDSP

/// One selectable hit of a trigger envelope: a step of a track in one
/// pattern (batch feedback 2, selected-hit triggers; per pattern since
/// multiple patterns, R5). Ordered by pattern, then track, then step.
/// Codable with `pattern` omitted when 0 and read as 0 when missing, so
/// files from before patterns, and pattern-0 hits, are unchanged.
struct EnvelopeHit: Hashable, Codable, Sendable, Comparable {
    let pattern: Int
    let track: Int
    let step: Int

    init(pattern: Int = 0, track: Int, step: Int) {
        self.pattern = pattern
        self.track = track
        self.step = step
    }

    /// The same hit in pattern `p`.
    func inPattern(_ p: Int) -> EnvelopeHit { EnvelopeHit(pattern: p, track: track, step: step) }

    static func < (a: EnvelopeHit, b: EnvelopeHit) -> Bool {
        if a.pattern != b.pattern { return a.pattern < b.pattern }
        return a.track != b.track ? a.track < b.track : a.step < b.step
    }

    private enum CodingKeys: String, CodingKey { case pattern, track, step }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pattern = try c.decodeIfPresent(Int.self, forKey: .pattern) ?? 0
        track = try c.decode(Int.self, forKey: .track)
        step = try c.decode(Int.self, forKey: .step)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if pattern != 0 { try c.encode(pattern, forKey: .pattern) }
        try c.encode(track, forKey: .track)
        try c.encode(step, forKey: .step)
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
    /// True when the config can start: a trigger track or any selected
    /// step in any pattern.
    var hasTrigger: Bool {
        if trigger >= 0 { return true }
        return withUnsafeBytes(of: stepMask) { raw in
            raw.bindMemory(to: UInt64.self).contains { $0 != 0 }
        }
    }

    /// True when `track` has a selected step in any pattern.
    func hasStepMask(track: Int) -> Bool {
        guard track >= 0, track < Int(GDSP_MAX_TRACKS) else { return false }
        for p in 0..<Int(GDSP_PATTERNS) where stepMask(pattern: p, track: track) != 0 { return true }
        return false
    }

    /// Pattern `pattern`'s selected-step mask of track `track` (bit s:
    /// step s); 0 for a bad index.
    func stepMask(pattern: Int, track: Int) -> UInt64 {
        guard let i = Self.maskIndex(pattern: pattern, track: track) else { return 0 }
        return withUnsafeBytes(of: stepMask) { $0.bindMemory(to: UInt64.self)[i] }
    }

    /// Set pattern `pattern`'s selected-step mask of track `track`
    /// (ignored for a bad index).
    mutating func setStepMask(_ mask: UInt64, pattern: Int, track: Int) {
        guard let i = Self.maskIndex(pattern: pattern, track: track) else { return }
        withUnsafeMutableBytes(of: &stepMask) { $0.bindMemory(to: UInt64.self)[i] = mask }
    }

    /// Row-major index of `stepMask[pattern][track]`, nil off the bank.
    private static func maskIndex(pattern: Int, track: Int) -> Int? {
        guard pattern >= 0, pattern < Int(GDSP_PATTERNS),
              track >= 0, track < Int(GDSP_MAX_TRACKS) else { return nil }
        return pattern * Int(GDSP_MAX_TRACKS) + track
    }
}

/// The envelope markers of the editor's mini step lane (ruling 19, 0.9.1
/// addendum): a step that triggers envelopes through their selected hits
/// shows one bar along its bottom edge.
enum MiniLaneEnvelopeDots {
    /// The envelopes (0-based, ascending) in `.selectedHits` whose
    /// selection holds `(track, step)` of pattern `pattern` (the selected
    /// one); empty when the step is not a hit.
    static func envelopes(track: Int, step: Int, pattern: Int, envelopes: [TriggerEnvelope],
                          isHit: Bool) -> [Int] {
        guard isHit else { return [] }
        let h = EnvelopeHit(pattern: pattern, track: track, step: step)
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

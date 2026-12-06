import Foundation

/// A whole pattern as copy / paste (and the whole-pattern undo of Task 5)
/// carry it: its rhythm (every track) and the trigger envelopes' selected
/// hits in it, one set per envelope. The hits are stored in pattern 0 and
/// re-keyed to the target pattern when applied.
struct PatternClipboard: Equatable {
    var rhythm: PatternRhythm
    var envelopeHits: [Set<EnvelopeHit>]
}

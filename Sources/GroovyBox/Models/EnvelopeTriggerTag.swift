import Foundation
import GroovyDSP

/// The small static tag on a trigger track's row header ("E1", "E1 E3",
/// "E2•"): which envelopes the track's hits start, and what each one
/// moves (plan ruling 19; 0.9.1 addendum, goal 7). It shows whenever an envelope's TRIGGER is the track,
/// or the envelope is on selected hits and its selection holds a step of
/// the track (batch feedback 2, ruling 20), with or without bindings, and also while the track is muted (a muted
/// track still fires its envelopes), so it explains why a silent track
/// moves other sounds.
struct EnvelopeTriggerTag: Equatable {
    struct Entry: Equatable {
        /// 0-based envelope index.
        let envelope: Int
        /// One text per binding, in binding order ("Bass Filter freq";
        /// a muted binding ends in " (off)").
        let targets: [String]
        /// True when the envelope reaches this track through custom hits
        /// (`.selectedHits`), not as its FIRES ON track: the label marks
        /// it "•".
        var custom: Bool = false
    }

    /// The marker after a custom-hits envelope's number ("E1•").
    static let customMarker = "\u{2022}"

    /// The widest label a row can show: every envelope, on custom hits.
    static var widestPossibleLabel: String {
        EnvelopeTriggerTag(entries: (0..<Int(GDSP_ENVELOPES)).map {
            Entry(envelope: $0, targets: [], custom: true)
        }).label
    }

    /// The envelopes this track triggers, lowest first.
    let entries: [Entry]

    /// "E" and the number per envelope, space separated, a custom-hits
    /// envelope marked: "E1", "E1 E3", "E1• E3".
    var label: String {
        entries.map { "E\($0.envelope + 1)" + ($0.custom ? Self.customMarker : "") }
            .joined(separator: " ")
    }

    /// One line per envelope: "ENV 1: Bass Filter freq, Snare HEAD FREQ",
    /// or "ENV 2: no targets".
    var tooltip: String {
        entries.map { e in
            let list = e.targets.isEmpty ? "no targets" : e.targets.joined(separator: ", ")
            return "ENV \(e.envelope + 1): \(list)"
        }.joined(separator: "\n")
    }

    /// "Triggers envelope 1", "Triggers envelopes 1 and 3",
    /// "Triggers envelopes 1, 2 and 4"; a custom-hits envelope adds
    /// " on custom hits" ("Triggers envelope 1 on custom hits",
    /// "Triggers envelopes 1 on custom hits and 3").
    var accessibilityLabel: String {
        let nums = entries.map { "\($0.envelope + 1)" + ($0.custom ? " on custom hits" : "") }
        guard nums.count > 1 else { return "Triggers envelope \(nums.first ?? "")" }
        return "Triggers envelopes \(nums.dropLast().joined(separator: ", ")) and \(nums.last!)"
    }

    /// The first (lowest) envelope listed; the tag opens the routing
    /// window on it.
    var firstEnvelope: Int { entries.first?.envelope ?? 0 }

    /// The tag of `trackIndex`, or nil when no envelope's TRIGGER is it and
    /// no envelope on selected hits holds one of its steps (a stored
    /// selection of an envelope on a track or None does not count).
    /// `describe(target, enabled)` gives a binding's text (track and
    /// knob); a muted binding (`enabled` false) gets " (off)" appended
    /// here. The track's mute or solo state plays no part.
    /// A selected hit counts only when it belongs to pattern `pattern`
    /// (the selected one) and `isPlayable` (a hit within the track's
    /// length, as the TRIGGER menu's "N hits" counts it).
    static func make(trackIndex: Int, envelopes: [TriggerEnvelope], pattern: Int,
                     isPlayable: (EnvelopeHit) -> Bool = { _ in true },
                     describe: (LFOTarget, Bool) -> String) -> EnvelopeTriggerTag? {
        var entries: [Entry] = []
        for (i, env) in envelopes.enumerated()
        where env.trigger == trackIndex
            || (env.source == .selectedHits
                && env.selectedHits.contains {
                    $0.pattern == pattern && $0.track == trackIndex && isPlayable($0)
                }) {
            let targets = env.bindings.map { b in
                describe(b.target, b.enabled) + (b.enabled ? "" : " (off)")
            }
            entries.append(Entry(envelope: i, targets: targets, custom: env.source == .selectedHits))
        }
        return entries.isEmpty ? nil : EnvelopeTriggerTag(entries: entries)
    }
}

/// Where the trigger tags sit in the step grid (0.9.1 addendum, goal 7):
/// in a column of their own right after each row's name pill, inside the
/// row, the same for selected and unselected rows, so a tag never reaches
/// into another row or onto a filled pill. Every row reserves the same
/// width, the widest tag's (the font is monospaced, so the longest label
/// is the widest), so the step cells stay in line; with no tag on any row
/// the column is absent and the grid is as before.
struct EnvelopeTagColumn: Equatable {
    /// One entry per row of `Const.tracks`, nil for a row without a tag.
    let tags: [EnvelopeTriggerTag?]

    /// True when any row has a tag, so the column (and its share of the
    /// beat-marker inset) is laid out.
    var isShown: Bool { widestLabel != nil }

    /// The label that sets the column's width (the longest; the first of
    /// equal ones), nil without tags.
    var widestLabel: String? {
        tags.compactMap { $0?.label }.reduce(nil) { best, l in
            guard let best else { return l }
            return l.count > best.count ? l : best
        }
    }

    /// The tag drawn in `row`'s column (only the row's own tag).
    func tag(row: Int) -> EnvelopeTriggerTag? {
        tags.indices.contains(row) ? tags[row] : nil
    }
}

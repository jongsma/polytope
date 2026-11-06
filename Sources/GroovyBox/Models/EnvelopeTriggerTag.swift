import Foundation

/// The small static tag on a trigger track's row header ("E1", "E13"):
/// which envelopes the track's hits start, and what each one moves
/// (plan ruling 19). It shows whenever an envelope's TRIGGER is the track,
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
    }

    /// The envelopes this track triggers, lowest first.
    let entries: [Entry]

    /// Compact label: "E" and the envelope numbers ("E1", "E13", "E1234").
    var label: String {
        "E" + entries.map { String($0.envelope + 1) }.joined()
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
    /// "Triggers envelopes 1, 2 and 4".
    var accessibilityLabel: String {
        let nums = entries.map { String($0.envelope + 1) }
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
    /// A selected hit counts only when `isPlayable` (a hit within the
    /// track's length, as the TRIGGER menu's "N hits" counts it).
    static func make(trackIndex: Int, envelopes: [TriggerEnvelope],
                     isPlayable: (EnvelopeHit) -> Bool = { _ in true },
                     describe: (LFOTarget, Bool) -> String) -> EnvelopeTriggerTag? {
        var entries: [Entry] = []
        for (i, env) in envelopes.enumerated()
        where env.trigger == trackIndex
            || (env.source == .selectedHits
                && env.selectedHits.contains { $0.track == trackIndex && isPlayable($0) }) {
            let targets = env.bindings.map { b in
                describe(b.target, b.enabled) + (b.enabled ? "" : " (off)")
            }
            entries.append(Entry(envelope: i, targets: targets))
        }
        return entries.isEmpty ? nil : EnvelopeTriggerTag(entries: entries)
    }
}

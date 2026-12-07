import Foundation

/// One letter of a song row's MUTE column: the track's initial, and
/// whether the row mutes that track.
struct MuteLetter: Equatable {
    let letter: Character
    let muted: Bool
}

/// One row of the SONG panel (`SongPanel`) as plain state, so its columns
/// and VoiceOver label are tested without a view. `index` is the row's
/// place in the song, `id` its stable row id (`SongRow.id`).
struct SongRowModel: Equatable {
    let id: Int
    let index: Int
    /// The row number in hex, "00"-"7F" (tracker style).
    let number: String
    /// The pattern, 1-based: "01"-"16".
    let pattern: String
    /// "x4".
    let repeats: String
    /// One letter per track, in `Const.tracks` order.
    let mutes: [MuteLetter]
    /// "00:32-00:48": the row's start and end, rounded down to the second.
    let time: String
    /// The callback plays this row.
    let isPlaying: Bool
    /// The selected row (Play in SONG starts here).
    let isSelected: Bool
    /// "Row 01, pattern 2, 2 times, snare muted, 0:32 to 0:48, playing".
    let accessibilityLabel: String

    /// The panel's rows. `playingRow` is the playing row's index (-1 for
    /// none), `selected` the selected row's id. `trackNames` are the
    /// tracks' display names in `Const.tracks` order: each MUTE letter is
    /// its name's first letter, uppercased (an empty or missing name falls
    /// back to the default label's, `Const.trackLabels`).
    static func rows(song: Song, masterLength: (Int) -> Int, stepSamples: Int,
                     playingRow: Int, selected: Int?, trackNames: [String]) -> [SongRowModel] {
        let names: [String] = Const.tracks.indices.map { t in
            let name = t < trackNames.count ? trackNames[t].trimmingCharacters(in: .whitespaces) : ""
            return name.isEmpty ? Const.trackLabels[Const.tracks[t]] ?? Const.tracks[t] : name
        }
        // The first character, uppercased; `uppercased()` can return more than
        // one character ("ß" -> "SS"), and `Character(_:)` traps on that, so
        // a track name from a file could crash the panel. Take the first.
        let letters: [Character] = names.map { $0.prefix(1).uppercased().first ?? "?" }
        var start = 0
        return song.rows.enumerated().map { index, row in
            let duration = SongTiming.rowDurationSamples(row, stepSamples: stepSamples,
                                                         masterLength: masterLength)
            let end = start + duration
            defer { start = end }
            let mutes = Const.tracks.indices.map { t in
                MuteLetter(letter: letters[t], muted: row.muteMask & (1 << t) != 0)
            }
            let number = String(format: "%02X", index)
            let isPlaying = index == playingRow
            var parts = ["Row \(number)",
                         "pattern \(row.pattern + 1)",
                         row.repeats == 1 ? "1 time" : "\(row.repeats) times"]
            let muted = Const.tracks.indices.filter { mutes[$0].muted }.map { names[$0].lowercased() }
            if !muted.isEmpty { parts.append("\(spokenList(muted)) muted") }
            parts.append("\(spokenTime(start)) to \(spokenTime(end))")
            if isPlaying { parts.append("playing") }
            return SongRowModel(id: row.id,
                                index: index,
                                number: number,
                                pattern: String(format: "%02d", row.pattern + 1),
                                repeats: "x\(row.repeats)",
                                mutes: mutes,
                                time: "\(SongTiming.mmss(samples: start))-\(SongTiming.mmss(samples: end))",
                                isPlaying: isPlaying,
                                isSelected: row.id == selected,
                                accessibilityLabel: parts.joined(separator: ", "))
        }
    }

    /// The whole song's length, "mm:ss".
    static func total(song: Song, masterLength: (Int) -> Int, stepSamples: Int) -> String {
        SongTiming.mmss(samples: SongTiming.totalSamples(song: song, stepSamples: stepSamples,
                                                         masterLength: masterLength))
    }

    /// The toolbar's SONG clock, "00:41 / 01:20".
    static func clock(elapsedSamples: Int, totalSamples: Int) -> String {
        "\(SongTiming.mmss(samples: elapsedSamples)) / \(SongTiming.mmss(samples: totalSamples))"
    }

    /// The clock's elapsed part: the song position while a song plays
    /// (`playingElapsed` >= 0), else where Play would start (the selected
    /// row's start; row 00 without a selection).
    static func clockElapsed(playingElapsed: Int, song: Song, selected: Int?,
                             masterLength: (Int) -> Int, stepSamples: Int) -> Int {
        if playingElapsed >= 0 { return playingElapsed }
        let index = selected.flatMap { song.index(ofID: $0) } ?? 0
        return SongTiming.rowStartSamples(song: song, upTo: index, stepSamples: stepSamples,
                                          masterLength: masterLength)
    }

    /// "kick", "kick and bass", "kick, snare and hihat".
    private static func spokenList(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }

    /// "0:32" (minutes without a leading zero, for VoiceOver).
    private static func spokenTime(_ samples: Int) -> String {
        let seconds = max(0, samples) / Const.sampleRate
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}

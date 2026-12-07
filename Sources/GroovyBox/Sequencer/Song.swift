import Foundation

/// One song row: a pattern played for `repeats` passes, with per-track
/// mutes (bit `t` = `Const.tracks[t]` muted). `id` is unique within the
/// session and never reused (the caller owns the counter).
struct SongRow: Equatable, Sendable {
    var id: Int
    var pattern: Int
    var repeats: Int
    var muteMask: Int
}

/// An ordered list of rows plus the LOOP flag. A plain value type: it is
/// copied into the audio-thread triple-buffer slots.
struct Song: Equatable, Sendable {
    var rows: [SongRow]
    var loop: Bool

    static let empty = Song(rows: [], loop: false)

    static let allMutesMask = (1 << Const.tracks.count) - 1

    var maxRowID: Int { rows.map(\.id).max() ?? -1 }

    func index(ofID id: Int) -> Int? { rows.firstIndex { $0.id == id } }

    private static func clean(_ row: SongRow) -> SongRow {
        SongRow(id: row.id,
                pattern: min(max(row.pattern, 0), Const.patternCount - 1),
                repeats: min(max(row.repeats, 1), Const.songMaxRepeats),
                muteMask: row.muteMask & allMutesMask)
    }

    /// Inserts a row (repeats 1, no mutes) after `index` (nil appends).
    /// Returns the new row's index, or nil when the song is full.
    @discardableResult
    mutating func insert(after index: Int?, pattern: Int, id: Int) -> Int? {
        guard rows.count < Const.songMaxRows else { return nil }
        let at = index.map { min(max($0 + 1, 0), rows.count) } ?? rows.count
        rows.insert(Song.clean(SongRow(id: id, pattern: pattern, repeats: 1, muteMask: 0)), at: at)
        return at
    }

    /// Copies the row at `index` right after it under `id`. Returns the
    /// copy's index, or nil when full or `index` is out of range.
    @discardableResult
    mutating func duplicate(at index: Int, id: Int) -> Int? {
        guard rows.indices.contains(index), rows.count < Const.songMaxRows else { return nil }
        var copy = rows[index]
        copy.id = id
        rows.insert(copy, at: index + 1)
        return index + 1
    }

    mutating func delete(at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }

    /// Moves the row at `from` so it ends up at index `to` (clamped).
    mutating func move(from: Int, to: Int) {
        guard rows.indices.contains(from) else { return }
        let dest = min(max(to, 0), rows.count - 1)
        guard dest != from else { return }
        rows.insert(rows.remove(at: from), at: dest)
    }

    mutating func setPattern(_ pattern: Int, at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].pattern = min(max(pattern, 0), Const.patternCount - 1)
    }

    mutating func setRepeats(_ repeats: Int, at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].repeats = min(max(repeats, 1), Const.songMaxRepeats)
    }

    mutating func toggleMute(track: Int, at index: Int) {
        guard rows.indices.contains(index), Const.tracks.indices.contains(track) else { return }
        rows[index].muteMask ^= 1 << track
    }
}

/// Song timing, pure and UI-thread only. `masterLength` maps a pattern
/// index to its master length in steps.
enum SongTiming {
    static func rowSteps(_ row: SongRow, masterLength: (Int) -> Int) -> Int {
        row.repeats * max(1, masterLength(row.pattern))
    }

    /// Steps before row `index` (rows before it, clamped to the song).
    static func rowStartSteps(song: Song, upTo index: Int, masterLength: (Int) -> Int) -> Int {
        song.rows.prefix(max(0, index)).reduce(0) { $0 + rowSteps($1, masterLength: masterLength) }
    }

    static func totalSteps(song: Song, masterLength: (Int) -> Int) -> Int {
        rowStartSteps(song: song, upTo: song.rows.count, masterLength: masterLength)
    }

    static func rowStartSamples(song: Song, upTo index: Int, stepSamples: Int,
                                masterLength: (Int) -> Int) -> Int {
        rowStartSteps(song: song, upTo: index, masterLength: masterLength) * stepSamples
    }

    static func rowDurationSamples(_ row: SongRow, stepSamples: Int,
                                   masterLength: (Int) -> Int) -> Int {
        rowSteps(row, masterLength: masterLength) * stepSamples
    }

    static func totalSamples(song: Song, stepSamples: Int, masterLength: (Int) -> Int) -> Int {
        totalSteps(song: song, masterLength: masterLength) * stepSamples
    }

    /// `"%02d:%02d"` of whole seconds, rounded down; minutes may pass 99.
    static func mmss(samples: Int) -> String {
        let seconds = max(0, samples) / Const.sampleRate
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

/// The one heap atomic word the callback publishes for the UI: -1 when no
/// song plays, else `ended << 23 | row << 16 | min(rowSteps, 0xFFFF)`.
enum SongState {
    static func pack(row: Int, rowSteps: Int, ended: Bool) -> Int32 {
        let r = min(max(row, 0), Const.songMaxRows - 1)
        let s = min(max(rowSteps, 0), 0xFFFF)
        return Int32((ended ? 1 << 23 : 0) | r << 16 | s)
    }

    static func unpack(_ v: Int32) -> (row: Int, rowSteps: Int, ended: Bool)? {
        guard v >= 0 else { return nil }
        let x = Int(v)
        return (row: (x >> 16) & 0x7F, rowSteps: x & 0xFFFF, ended: (x >> 23) & 1 == 1)
    }
}

extension SequencerPattern {
    /// Pattern `index`'s master length (the selected one reads the working copy).
    func songMasterLength(ofPattern index: Int) -> Int {
        masterLength(ofPattern: index)
    }

    /// Whole song length in samples at the current tempo.
    var songTotalSamples: Int {
        SongTiming.totalSamples(song: song,
                                stepSamples: SequencerPosition.stepSamples(bpm: bpm),
                                masterLength: { songMasterLength(ofPattern: $0) })
    }
}

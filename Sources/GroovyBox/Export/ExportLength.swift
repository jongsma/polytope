import Foundation

/// The export sheet's LENGTH choice.
enum ExportLengthChoice: String, CaseIterable {
    /// The master length: shorter tracks cycle inside it.
    case longestTrack
    /// Until every track lines up again (`ExportLength.fullCycleSteps`).
    case fullCycle

    var displayName: String {
        switch self {
        case .longestTrack: return "Longest track"
        case .fullCycle: return "Full cycle"
        }
    }
}

/// What an export renders (S13): the selected pattern (LENGTH, REPEAT,
/// TAIL apply) or the song from row 00 (always RING OUT).
enum ExportSource: String, CaseIterable, Sendable {
    case pattern, song

    var displayName: String {
        switch self {
        case .pattern: return "Pattern"
        case .song: return "Song"
        }
    }
}

/// Export length in steps, shared by audio and MIDI (R9-R12). REPEAT
/// multiplies the chosen length into one continuous run.
enum ExportLength {
    /// Full cycle times REPEAT may not exceed this much audio (R11).
    static let fullCycleCapSeconds = 600
    /// A song export may not be longer than this (before its RING OUT
    /// tail); the song itself may be.
    static let songCapSeconds = 1800

    /// True when a song of `totalSamples` (`SongTiming.totalSamples`) is
    /// within `songCapSeconds`.
    static func songAvailable(totalSamples: Int) -> Bool {
        totalSamples <= songCapSeconds * Const.sampleRate
    }
    /// The groove's repeat period in steps: the smallest `p` dividing the
    /// offset table's length (64, the 16-step style repeated) such that the
    /// offsets repeat every `p`. Straight (all equal) gives 1, a 16th swing
    /// 2. The callback indexes the groove by elapsed steps (plan review 2),
    /// so the swing lines up again every `p` steps.
    static func groovePeriod(_ offsets: [Double]) -> Int {
        let n = offsets.count
        guard n > 1 else { return 1 }
        for period in 1..<n where n % period == 0 {
            if (period..<n).allSatisfy({ offsets[$0] == offsets[$0 % period] }) {
                return period
            }
        }
        return n
    }

    /// True if the track has a hit within its length: a step, or a stem
    /// hit on a multi-stem row.
    static func hasHits(_ track: TrackState) -> Bool {
        let n = max(0, track.length)
        for row in [track.steps, track.stemA ?? [], track.stemB ?? []]
        where row.prefix(n).contains(true) {
            return true
        }
        return false
    }

    /// lcm of the master length, the length of every keep-running track
    /// with a hit within its length, and the groove period. A track that
    /// resets at the master repeats with it; an empty track never sounds,
    /// so it does not stretch the cycle, and neither does a muted or
    /// solo-hidden one (the callback skips it for triggers and chokes).
    /// Audible tracks with hits count whether or not they are exported:
    /// they still choke the exported ones. Six
    /// lengths of at most 64 and a period of at most 64 cannot overflow
    /// `Int`.
    static func fullCycleSteps(_ p: SequencerPattern) -> Int {
        var cycle = max(1, p.masterLength)
        for track in p.tracks where !track.resetAtMaster && p.isAudible(track) && hasHits(track) {
            cycle = lcm(cycle, max(1, track.length))
        }
        return lcm(cycle, groovePeriod(p.grooveOffsets))
    }

    /// One pass of the chosen length, in steps (before REPEAT).
    static func steps(_ choice: ExportLengthChoice, _ p: SequencerPattern) -> Int {
        switch choice {
        case .longestTrack: return max(1, p.masterLength)
        case .fullCycle: return fullCycleSteps(p)
        }
    }

    /// Longest track: always. Full cycle: when the cycle times
    /// `repetitions` fits `fullCycleCapSeconds` at the pattern's tempo.
    static func isAvailable(_ choice: ExportLengthChoice, _ p: SequencerPattern,
                            repetitions: Int) -> Bool {
        switch choice {
        case .longestTrack:
            return true
        case .fullCycle:
            let samples = SequencerPosition.stepSamples(bpm: p.bpm) * fullCycleSteps(p)
                * max(1, repetitions)
            return samples <= fullCycleCapSeconds * Const.sampleRate
        }
    }

    /// `choice` if it is available, else Longest track (R12's fallback
    /// when REPEAT or the tempo pushes Full cycle over the cap).
    static func resolved(_ choice: ExportLengthChoice, _ p: SequencerPattern,
                         repetitions: Int) -> ExportLengthChoice {
        isAvailable(choice, p, repetitions: repetitions) ? choice : .longestTrack
    }

    static func gcd(_ a: Int, _ b: Int) -> Int {
        var (x, y) = (abs(a), abs(b))
        while y != 0 { (x, y) = (y, x % y) }
        return x
    }

    static func lcm(_ a: Int, _ b: Int) -> Int {
        guard a != 0, b != 0 else { return 0 }
        return a / gcd(a, b) * b
    }
}

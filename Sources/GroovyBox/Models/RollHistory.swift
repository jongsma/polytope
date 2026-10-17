import Foundation

/// Step-back history for randomise / mutate rolls: per track, one stack
/// for the sound (synth params) and one for the pattern, each holding the
/// state from before the last `capacity` rolls. In memory only.
/// Main-thread only (UI state); `@unchecked Sendable` so it can live on
/// `SequencerEngine`, like `ModulationAssignState`.
@Observable
final class RollHistory: @unchecked Sendable {
    static let capacity = 16

    private var sound: [String: [[String: Double]]] = [:]
    private var pattern: [String: [PatternSnapshot]] = [:]
    private var revisions: [String: Int] = [:]

    /// Bumps on every pattern push and pop. The editor keys the algorithm
    /// controls on it so their `@State` reloads after a roll or Back.
    func patternRevision(track: String) -> Int {
        revisions[track, default: 0]
    }

    /// Pattern undo and redo bump this too, so the controls reload.
    func bumpPatternRevision(track: String) {
        revisions[track, default: 0] += 1
    }

    func pushSound(_ params: [String: Double], track: String) {
        sound[track, default: []].append(params)
        trim(&sound, track)
    }

    func popSound(track: String) -> [String: Double]? {
        sound[track]?.popLast()
    }

    func canPopSound(track: String) -> Bool {
        !(sound[track]?.isEmpty ?? true)
    }

    func pushPattern(_ snapshot: PatternSnapshot, track: String) {
        pattern[track, default: []].append(snapshot)
        revisions[track, default: 0] += 1
        trim(&pattern, track)
    }

    func popPattern(track: String) -> PatternSnapshot? {
        revisions[track, default: 0] += 1
        return pattern[track]?.popLast()
    }

    func canPopPattern(track: String) -> Bool {
        !(pattern[track]?.isEmpty ?? true)
    }

    /// Old params do not fit a new engine; called on engine change and
    /// sound-preset load.
    func clearSound(track: String) {
        sound[track] = nil
    }

    /// Called when a pattern preset is opened.
    func clearAll() {
        sound = [:]
        pattern = [:]
    }

    private func trim<T>(_ stacks: inout [String: [T]], _ track: String) {
        if let count = stacks[track]?.count, count > Self.capacity {
            stacks[track]?.removeFirst(count - Self.capacity)
        }
    }
}

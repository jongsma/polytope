import Foundation
import SwiftUI
import os

@Observable
final class PatternView: @unchecked Sendable {
    private(set) var pending: SequencerPattern

    /// Thread-safe swap flag. Set by UI thread, read/cleared by audio thread.
    private let _needsSwap = OSAllocatedUnfairLock(initialState: false)

    /// Snapshot of pending for the audio thread to read.
    /// Updated under lock when needsSwap is set.
    private let _snapshot = OSAllocatedUnfairLock(initialState: SequencerPattern())

    // Synth params and ranges (for UI knobs, not used by audio thread)
    var params: [String: [String: Double]] = [:]
    var paramRanges: [String: [String: ClosedRange<Double>]] = [:]

    init(_ pattern: SequencerPattern = SequencerPattern()) {
        self.pending = pattern
        _snapshot.withLock { $0 = pattern }
    }

    /// Check if a swap is pending (audio thread calls this).
    var needsSwap: Bool {
        get { _needsSwap.withLock { $0 } }
        set {
            _needsSwap.withLock { $0 = newValue }
            if newValue {
                // Snapshot the current pending state for the audio thread
                let snap = pending
                _snapshot.withLock { $0 = snap }
            }
        }
    }

    /// Get thread-safe snapshot of pending pattern (audio thread calls this).
    var snapshot: SequencerPattern {
        _snapshot.withLock { $0 }
    }

    /// Clear the swap flag (audio thread calls this after swapping).
    func clearSwap() {
        _needsSwap.withLock { $0 = false }
    }

    // MARK: - Read accessors for UI binding

    var stepCount: Int { pending.stepCount }
    var bpm: Double {
        get { pending.bpm }
        set { pending.bpm = newValue; needsSwap = true }
    }
    var groove: String { pending.groove }
    var bassNotes: [String] {
        get { pending.bassNotes }
        set { pending.bassNotes = newValue; needsSwap = true }
    }

    // MARK: - Track accessors

    func steps(for track: String) -> [Bool] {
        guard let idx = pending.trackIndex(for: track) else { return [] }
        return pending.tracks[idx].steps
    }

    func velocities(for track: String) -> [Float] {
        guard let idx = pending.trackIndex(for: track) else { return [] }
        return pending.tracks[idx].velocities
    }

    func gain(for track: String) -> Float {
        guard let idx = pending.trackIndex(for: track) else { return 1.0 }
        return pending.tracks[idx].gain
    }

    func isStepActive(track: String, step: Int) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        return pending.tracks[idx].steps[step]
    }

    func velocity(track: String, step: Int) -> Double {
        guard let idx = pending.trackIndex(for: track) else { return 1.0 }
        return Double(pending.tracks[idx].velocities[step])
    }

    // MARK: - Mutations (set needsSwap)

    func setStep(track: String, step: Int, active: Bool) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].steps[step] = active
        needsSwap = true
    }

    func toggleStep(track: String, step: Int) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].steps[step].toggle()
        needsSwap = true
    }

    func setVelocity(track: String, step: Int, velocity: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].velocities[step] = velocity
        needsSwap = true
    }

    func setGain(track: String, gain: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].gain = gain
        needsSwap = true
    }

    func setMuted(track: String, muted: Bool) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].muted = muted
        needsSwap = true
    }

    func setGroove(_ name: String) {
        pending.setGroove(name)
        needsSwap = true
    }

    func setStepCount(_ count: Int) {
        pending.setStepCount(count)
        needsSwap = true
    }

    func setBassNote(step: Int, note: String) {
        pending.bassNotes[step] = note
        needsSwap = true
    }

    func clearTrack(_ track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].steps = [Bool](repeating: false, count: pending.stepCount)
        needsSwap = true
    }

    func clearAll() {
        for i in 0..<pending.tracks.count {
            pending.tracks[i].steps = [Bool](repeating: false, count: pending.stepCount)
        }
        needsSwap = true
    }

    // MARK: - Engine defaults

    func loadDefaultsFromEngines() {
        for track in pending.tracks {
            params[track.name] = track.engine.defaultParams
            paramRanges[track.name] = track.engine.paramRanges
        }
    }

    var gains: [String: Double] {
        get {
            Dictionary(uniqueKeysWithValues: pending.tracks.map { ($0.name, Double($0.gain)) })
        }
        set {
            for (name, val) in newValue {
                setGain(track: name, gain: Float(val))
            }
        }
    }
}

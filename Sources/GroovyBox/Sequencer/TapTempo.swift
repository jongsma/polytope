import Foundation

/// Rolling tap-tempo estimator. Records tap timestamps and reports BPM
/// from the average inter-tap interval. The buffer is capped at four taps
/// (three intervals) so the readout follows recent tempo changes without
/// being thrown by a single jittery tap. Any gap longer than `resetAfter`
/// drops the prior history and treats the new tap as the start of a fresh
/// sequence.
struct TapTempoTracker {
    /// Seconds without a tap before the buffer is cleared on the next tap.
    let resetAfter: TimeInterval = 2.0
    /// Maximum taps remembered. Three inter-tap intervals smooth jitter
    /// without lagging behind real tempo changes.
    let maxTaps = 4

    private(set) var taps: [TimeInterval] = []

    /// Register a tap at the given timestamp and return the new BPM, or
    /// nil if there aren't yet enough taps to compute one.
    @discardableResult
    mutating func tap(at time: TimeInterval, bpmRange: ClosedRange<Double> = 40...300) -> Double? {
        if let last = taps.last, time - last > resetAfter {
            taps.removeAll(keepingCapacity: true)
        }
        taps.append(time)
        if taps.count > maxTaps {
            taps.removeFirst(taps.count - maxTaps)
        }
        guard taps.count >= 2 else { return nil }
        let totalGap = taps.last! - taps.first!
        let intervals = Double(taps.count - 1)
        let avgSeconds = totalGap / intervals
        guard avgSeconds > 0 else { return nil }
        let bpm = 60.0 / avgSeconds
        return min(max(bpm, bpmRange.lowerBound), bpmRange.upperBound)
    }

    mutating func reset() {
        taps.removeAll(keepingCapacity: true)
    }
}

import Foundation

/// Mutate = small nudge around the current sound; Randomise = fresh roll.
enum RollKind { case mutate, randomise }

/// Pure randomiser for a track's synth params. All maths happens in knob
/// position space (`ParamCurve`), so a roll feels like turning knobs.
/// Keys without a range, and `skippedKeys`, are copied through unchanged.
enum SoundRandomiser {
    static let mutateSpan = 0.10
    static let discreteMutateProbability = 0.15
    /// Owned by the pitch lane, never rolled.
    static let skippedKeys: Set<String> = ["note_hz"]
    /// Tune knobs roll within this semitone span (ruling R5), linearly.
    static let tuneRollRange: ClosedRange<Double> = -7...7

    static func roll<R: RandomNumberGenerator>(
        _ kind: RollKind, params: [String: Double], ranges: [String: ClosedRange<Double>],
        discrete: [String: [String]], using rng: inout R) -> [String: Double] {
        switch kind {
        case .mutate: return mutate(params: params, ranges: ranges, discrete: discrete, using: &rng)
        case .randomise: return randomise(params: params, ranges: ranges, discrete: discrete, using: &rng)
        }
    }

    static func randomise<R: RandomNumberGenerator>(
        params: [String: Double], ranges: [String: ClosedRange<Double>],
        discrete: [String: [String]], using rng: inout R) -> [String: Double] {
        var out = params
        for key in params.keys.sorted() {   // sorted: deterministic under a seeded RNG
            guard !skippedKeys.contains(key), let range = ranges[key] else { continue }
            if let labels = discrete[key], !labels.isEmpty {
                out[key] = range.lowerBound.rounded() + Double(Int.random(in: 0..<labels.count, using: &rng))
            } else if key.hasSuffix("_tune") {
                out[key] = Double.random(in: tuneRollRange, using: &rng)
            } else {
                let n = Double.random(in: 0...1, using: &rng)
                out[key] = ParamCurve.denormalise(n, range: range, curve: ParamCurve.knobCurve(for: key))
            }
        }
        return out
    }

    static func mutate<R: RandomNumberGenerator>(
        params: [String: Double], ranges: [String: ClosedRange<Double>],
        discrete: [String: [String]], using rng: inout R) -> [String: Double] {
        var out = params
        for key in params.keys.sorted() {
            guard !skippedKeys.contains(key), let range = ranges[key], let value = params[key] else { continue }
            if let labels = discrete[key], !labels.isEmpty {
                let lower = Int(range.lowerBound.rounded())
                let current = min(labels.count - 1, max(0, Int((value.isFinite ? value : range.lowerBound).rounded()) - lower))
                var index = current
                if labels.count > 1, Double.random(in: 0..<1, using: &rng) < discreteMutateProbability {
                    index = Int.random(in: 0..<(labels.count - 1), using: &rng)
                    if index >= current { index += 1 }
                }
                out[key] = Double(lower + index)
            } else if key.hasSuffix("_tune") {
                let span = (range.upperBound - range.lowerBound) * mutateSpan
                let base = value.isFinite ? value : 0
                let moved = base + Double.random(in: -span...span, using: &rng)
                out[key] = min(tuneRollRange.upperBound, max(tuneRollRange.lowerBound, moved))
            } else {
                let curve = ParamCurve.knobCurve(for: key)
                let n = ParamCurve.normalise(value, range: range, curve: curve)
                let moved = n + Double.random(in: -mutateSpan...mutateSpan, using: &rng)
                out[key] = ParamCurve.denormalise(moved, range: range, curve: curve)
            }
        }
        return out
    }
}

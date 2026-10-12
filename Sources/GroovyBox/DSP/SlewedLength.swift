import Foundation

/// Slew-limited delay-line length for tape-style modulation: the read
/// position glides toward its target instead of jumping, so a modulated
/// time / size bends echo pitch rather than clicking. Moving the read
/// offset by d samples per sample plays back at ratio (1 - d); the 0.5
/// limit bounds the bend to between -1 octave and +7 semitones.
/// Allocation-free value type; one per delay line, owned by the effect.
struct SlewedLength {
    static let maxStepPerSample: Float = 0.5

    private(set) var current: Float

    init(_ value: Float) { current = value }

    mutating func reset(to value: Float) { current = value }

    /// Advance one sample toward `target`; returns the new length.
    /// `maxStep` lets an effect tighten the limit when several reads scale
    /// with this length (Euclidean taps read at `slot * length`).
    @inline(__always)
    mutating func next(toward target: Float, maxStep: Float = SlewedLength.maxStepPerSample) -> Float {
        let d = target - current
        // Land on `target` exactly (not current + d, which can miss by an
        // ulp) so `isSettled(at:)` becomes true and the effect can return
        // to its unmodulated path.
        if d > maxStep { current += maxStep }
        else if d < -maxStep { current -= maxStep }
        else { current = target }
        return current
    }

    /// True once `current` has reached `target` exactly; the effect may
    /// then return to its unmodulated (bit-identical) read path.
    @inline(__always)
    func isSettled(at target: Float) -> Bool { current == target }
}

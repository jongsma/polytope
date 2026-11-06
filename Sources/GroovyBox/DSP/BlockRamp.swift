import Foundation

/// A per-sample linear ramp of one Float across an audio block.
///
/// Parameters that the LFO moves once per block (wet/dry mix, loop gains)
/// click if they step at the block edge. A `BlockRamp` spreads that step
/// across the block instead: `begin(target:frames:)` sets the per-sample
/// increment from `current` to the new target, each `next()` advances one
/// sample (incrementing first, so the block's last sample sits on the
/// target), and `land()` puts `current` exactly on the target at block
/// end so accumulated rounding never drifts across blocks.
///
/// `beginBlock(target:modulated:frames:)` wraps the trailing-glide rule
/// every effect uses: ramp while the offset is non-zero and for one more
/// block after it returns to zero (the glide back to the base); otherwise
/// snap onto the target and let the caller run its unramped, per-block
/// code path, so unmodulated output stays bit-identical.
///
/// A fresh ramp (or one after `reset()`) is unprimed: its first block
/// snaps to the target, since there is no earlier value to glide from.
///
/// Value type, no storage beyond four scalars and three flags: safe to use
/// (and copy) on the audio thread.
struct BlockRamp {
    /// The value in use. During a block it is the last value `next()`
    /// returned; between blocks it is the landed target.
    private(set) var current: Float
    private(set) var target: Float
    private var step: Float = 0
    private var primed: Bool
    private var rampedLast = false
    /// What the last `beginBlock` returned (a test probe: the trailing
    /// glide block must ramp although it is unmodulated).
    private(set) var lastBlockRamped = false

    /// An unprimed ramp: the first `beginBlock` snaps to its target.
    init() {
        current = 0
        target = 0
        primed = false
    }

    /// A ramp primed at `value`.
    init(_ value: Float) {
        current = value
        target = value
        primed = true
    }

    /// Ramp from `current` to `target` over `frames` samples. A zero-length
    /// block divides by one, so `current` stays finite; `land()` then puts
    /// it on the target.
    @inline(__always)
    mutating func begin(target: Float, frames: Int) {
        self.target = target
        step = (target - current) / Float(max(1, frames))
    }

    /// Advance one sample and return the new value.
    @inline(__always)
    mutating func next() -> Float {
        current += step
        return current
    }

    /// End of block: sit exactly on the target.
    @inline(__always)
    mutating func land() {
        current = target
        step = 0
    }

    /// Jump to `value` with no ramp.
    @inline(__always)
    mutating func snap(to value: Float) {
        current = value
        target = value
        step = 0
        primed = true
    }

    /// Forget the history: the next `beginBlock` snaps to its target.
    mutating func reset() {
        step = 0
        primed = false
        rampedLast = false
    }

    /// Start a block under the trailing-glide rule. Returns true when the
    /// block ramps (call `next()` per sample and `land()` at the end);
    /// false when the ramp has settled and `current == target`, so the
    /// caller uses `target` directly on its unramped path.
    @inline(__always)
    mutating func beginBlock(target: Float, modulated: Bool, frames: Int) -> Bool {
        let ramping = modulated || rampedLast
        rampedLast = modulated
        lastBlockRamped = ramping
        if ramping && primed {
            begin(target: target, frames: frames)
        } else {
            snap(to: target)
        }
        return ramping
    }
}

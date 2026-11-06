import Accelerate
import GroovyDSP

/// A ramped input send in front of a per-track delay or reverb.
///
/// Bypassing a track must let its delay and reverb tails ring out, like a
/// send mute on a desk. The gate scales the effect's input by a gain `g`
/// and adds back the part of the dry signal the effect no longer sees:
///
///     out = E(g * x) + (1 - g) * x
///
/// With `g = 1` this is the plain effect. With `g = 0` the effect runs on
/// silence, so what is already echoing decays naturally, and the dry
/// signal passes at unity. `g` moves linearly over 5 ms
/// (`rampSamples(sampleRate:)`) whenever `target` changes, so neither edge
/// clicks.
///
/// A settled closed send feeds the effect zeros, so the output is
/// `E(0) + x`: the dry signal passes at unity whatever the effect does to
/// it. Every delay and reverb mixes its output as
/// `dry * (1 - mix) + wet * mix`, linear in the dry input; that only keeps
/// the 5 ms crossfade a straight level change (and the open path identical
/// to an ungated effect). A new effect should keep that mix shape.
///
/// Threading: `target` is written on the UI thread and read once per block
/// on the audio thread; it is one atomic word (the `Float`'s bit pattern in
/// a heap `GDSPAtomic`, release store / acquire load), so a read never
/// tears. `beginBlock` / `endBlock` run on the audio thread: no allocation and no
/// locks. All scratch is allocated in `init`, `GDSP_MAX_FRAMES` long by
/// default. `settle()` writes `current`, so it runs only when the callback
/// is not using this gate (transport stopped, export), or on the audio
/// thread itself.
///
/// Layer-rule exception (flagged in docs/plans/2026-10-31-fx-bypass-design.md):
/// this is new per-sample work in the Swift FX pass, limited to one vDSP
/// ramp, multiply and add per processor per block, and only while a send
/// is closed or ramping. An open, settled send takes one branch and does
/// no work. It moves to C++ together with delay and reverb (TODO.md,
/// "Move crush, stutter, delay and reverb to C++").
final class FXSendGate {
    /// Ramp length in samples: 5 ms, rounded.
    static func rampSamples(sampleRate: Int) -> Int {
        Int((Double(sampleRate) * 0.005).rounded())
    }

    /// 1 open, 0 closed. Written on the UI thread, read on the audio
    /// thread: stored as its bit pattern in `targetWord`.
    var target: Float {
        get { Float(bitPattern: UInt32(bitPattern: gdsp_atomic_load(targetWord))) }
        set { gdsp_atomic_store(targetWord, Int32(bitPattern: newValue.bitPattern)) }
    }

    /// `target`'s bit pattern. Heap memory, never `&property`.
    private let targetWord: UnsafeMutablePointer<GDSPAtomic>

    /// The audio thread's gain at the end of the last block.
    private(set) var current: Float = 1

    let capacity: Int
    let rampSamples: Int

    private var dryL: [Float]
    private var dryR: [Float]
    private var gain: [Float]
    private var oneMinusGain: [Float]
    /// Set by `beginBlock` for `endBlock`: the block was settled closed.
    private var settledClosed = false

    init(capacity: Int = Int(GDSP_MAX_FRAMES), sampleRate: Int = Const.sampleRate) {
        self.capacity = capacity
        self.rampSamples = max(1, Self.rampSamples(sampleRate: sampleRate))
        targetWord = .allocate(capacity: 1)
        targetWord.initialize(to: GDSPAtomic(v: Int32(bitPattern: Float(1).bitPattern)))
        dryL = [Float](repeating: 0, count: capacity)
        dryR = [Float](repeating: 0, count: capacity)
        gain = [Float](repeating: 0, count: capacity)
        oneMinusGain = [Float](repeating: 0, count: capacity)
    }

    deinit {
        targetWord.deallocate()
    }

    /// True when the send is open and settled: `beginBlock` would do no work.
    var isOpenAndSettled: Bool {
        current == 1 && min(max(target, 0), 1) == 1
    }

    /// Audio thread, before the effect runs. Returns false, touching
    /// nothing, when the send is open and settled, or when `frameCount`
    /// exceeds `capacity`. The render callback never exceeds it (it chunks
    /// at `GDSP_MAX_FRAMES`); export, which processes a whole file in one
    /// call, goes through `processInChunks` instead.
    /// Otherwise it gates the input in place and returns true; the caller
    /// must then call `endBlock` after the effect.
    func beginBlock(left: inout [Float], right: inout [Float], frameCount: Int) -> Bool {
        let t = min(max(target, 0), 1)
        if current == 1 && t == 1 { return false }
        // Debug only: a caller that breaks chunking would otherwise leak a
        // bypassed send silently. `processInChunks` never exceeds capacity.
        assert(frameCount <= capacity, "FXSendGate.beginBlock: frameCount exceeds capacity")
        guard frameCount > 0, frameCount <= capacity,
              left.count >= frameCount, right.count >= frameCount else { return false }
        let n = vDSP_Length(frameCount)

        // Keep the dry signal for endBlock.
        left.withUnsafeBufferPointer { src in
            dryL.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress!.update(from: src.baseAddress!, count: frameCount)
            }
        }
        right.withUnsafeBufferPointer { src in
            dryR.withUnsafeMutableBufferPointer { dst in
                dst.baseAddress!.update(from: src.baseAddress!, count: frameCount)
            }
        }

        if current == 0 && t == 0 {
            settledClosed = true
            vDSP_vclr(&left, 1, n)
            vDSP_vclr(&right, 1, n)
            return true
        }

        settledClosed = false
        let unit = 1 / Float(rampSamples)
        var step: Float = t > current ? unit : (t < current ? -unit : 0)
        var start = current + step
        var lo = min(current, t)
        var hi = max(current, t)
        gain.withUnsafeMutableBufferPointer { g in
            let p = g.baseAddress!
            vDSP_vramp(&start, &step, p, 1, n)
            // Never past the target, which also bounds it to [0, 1].
            vDSP_vclip(p, 1, &lo, &hi, p, 1, n)
        }
        // Land exactly on the target once the ramp is within rounding of it,
        // so the next block is settled.
        var end = gain[frameCount - 1]
        if abs(end - t) < 0.5 * unit {
            end = t
            gain[frameCount - 1] = t
        }
        current = end

        gain.withUnsafeBufferPointer { g in
            left.withUnsafeMutableBufferPointer { l in
                vDSP_vmul(l.baseAddress!, 1, g.baseAddress!, 1, l.baseAddress!, 1, n)
            }
            right.withUnsafeMutableBufferPointer { r in
                vDSP_vmul(r.baseAddress!, 1, g.baseAddress!, 1, r.baseAddress!, 1, n)
            }
        }
        return true
    }

    /// Audio thread, after the effect, only when `beginBlock` returned true.
    /// Adds back the dry signal the effect did not receive: `(1 - g) * x`.
    func endBlock(left: inout [Float], right: inout [Float], frameCount: Int) {
        let n = vDSP_Length(frameCount)
        if settledClosed {
            dryL.withUnsafeBufferPointer { d in
                left.withUnsafeMutableBufferPointer { l in
                    vDSP_vadd(l.baseAddress!, 1, d.baseAddress!, 1, l.baseAddress!, 1, n)
                }
            }
            dryR.withUnsafeBufferPointer { d in
                right.withUnsafeMutableBufferPointer { r in
                    vDSP_vadd(r.baseAddress!, 1, d.baseAddress!, 1, r.baseAddress!, 1, n)
                }
            }
            return
        }
        var minusOne: Float = -1
        var one: Float = 1
        vDSP_vsmsa(gain, 1, &minusOne, &one, &oneMinusGain, 1, n)
        oneMinusGain.withUnsafeBufferPointer { w in
            dryL.withUnsafeBufferPointer { d in
                left.withUnsafeMutableBufferPointer { l in
                    vDSP_vma(d.baseAddress!, 1, w.baseAddress!, 1,
                             l.baseAddress!, 1, l.baseAddress!, 1, n)
                }
            }
            dryR.withUnsafeBufferPointer { d in
                right.withUnsafeMutableBufferPointer { r in
                    vDSP_vma(d.baseAddress!, 1, w.baseAddress!, 1,
                             r.baseAddress!, 1, r.baseAddress!, 1, n)
                }
            }
        }
    }

    /// Offline only (export): runs `effect` over `frameCount` frames in
    /// chunks of at most `capacity`, gating each chunk, for a call longer
    /// than the scratch while the send is not open and settled. Export
    /// renders in 512-frame blocks (`OfflineRender`), so nothing calls this
    /// path today; it stays as a safety net for a whole-file call. The
    /// render callback never makes one, so this never runs on the audio
    /// thread. Allocates its chunk buffers.
    func processInChunks(left: inout [Float], right: inout [Float], frameCount: Int,
                         effect: (inout [Float], inout [Float], Int) -> Void) {
        let total = min(frameCount, left.count, right.count)
        var chunkL = [Float](repeating: 0, count: capacity)
        var chunkR = [Float](repeating: 0, count: capacity)
        var start = 0
        while start < total {
            let n = min(capacity, total - start)
            if n < chunkL.count {
                chunkL = [Float](repeating: 0, count: n)
                chunkR = [Float](repeating: 0, count: n)
            }
            for i in 0..<n {
                chunkL[i] = left[start + i]
                chunkR[i] = right[start + i]
            }
            let gated = beginBlock(left: &chunkL, right: &chunkR, frameCount: n)
            effect(&chunkL, &chunkR, n)
            if gated {
                endBlock(left: &chunkL, right: &chunkR, frameCount: n)
            }
            for i in 0..<n {
                left[start + i] = chunkL[i]
                right[start + i] = chunkR[i]
            }
            start += n
        }
    }

    /// Snaps the gain onto the target. Only when the callback is not using
    /// this gate, or from the audio thread itself.
    func settle() {
        current = min(max(target, 0), 1)
    }
}

import Foundation
import Accelerate

/// Per-track LFO offsets in normalised knob space (bipolar). Each row is
/// `stride` doubles: one per `ModTarget` (the FX / mix region, viewed by
/// `FXModulation`), then `synthSlotCount` synth-parameter slots in the
/// track engine's GroovyDSP slot order (the synth region, handed to the
/// voice pool via `synthBase()` with row stride `stride`). Allocated once
/// by `SequencerEngine`; the render callback zeroes it, accumulates every
/// enabled binding into it, and hands each track's FX row to the FX chain.
///
/// Audio-thread safe: fixed heap block, every method is pointer
/// arithmetic, no allocation, no locks. Single writer (the audio thread).
final class ModOffsetTable: @unchecked Sendable {
    /// Synth slots per row; matches `GDSP_SYNTH_SLOTS`.
    static let synthSlotCount = 32

    let trackCount: Int
    /// Doubles per track row: `ModTarget.count + synthSlotCount`.
    let stride: Int
    private let slotCount: Int
    private let storage: UnsafeMutablePointer<Double>

    init(trackCount: Int) {
        self.trackCount = max(0, trackCount)
        stride = ModTarget.count + Self.synthSlotCount
        slotCount = self.trackCount * stride
        storage = UnsafeMutablePointer<Double>.allocate(capacity: max(1, slotCount))
        storage.initialize(repeating: 0, count: max(1, slotCount))
    }

    deinit {
        storage.deinitialize(count: max(1, slotCount))
        storage.deallocate()
    }

    func zero() {
        vDSP_vclrD(storage, 1, vDSP_Length(slotCount))
    }

    @inline(__always)
    func add(_ v: Double, track: Int, target: ModTarget) {
        guard track >= 0, track < trackCount else { return }
        storage[track * stride + target.index] += v
    }

    @inline(__always)
    func set(_ v: Double, track: Int, target: ModTarget) {
        guard track >= 0, track < trackCount else { return }
        storage[track * stride + target.index] = v
    }

    @inline(__always)
    func offset(track: Int, target: ModTarget) -> Double {
        offset(track: track, index: target.index)
    }

    @inline(__always)
    func offset(track: Int, index: Int) -> Double {
        guard track >= 0, track < trackCount, index >= 0, index < ModTarget.count else { return 0 }
        return storage[track * stride + index]
    }

    /// Accumulate into synth slot `slot` of `track`; out-of-range is a no-op.
    @inline(__always)
    func addSynth(_ v: Double, track: Int, slot: Int) {
        guard track >= 0, track < trackCount, slot >= 0, slot < Self.synthSlotCount else { return }
        storage[track * stride + ModTarget.count + slot] += v
    }

    @inline(__always)
    func synthOffset(track: Int, slot: Int) -> Double {
        guard track >= 0, track < trackCount, slot >= 0, slot < Self.synthSlotCount else { return 0 }
        return storage[track * stride + ModTarget.count + slot]
    }

    /// Row 0's first synth slot; track t's synth row starts at
    /// `synthBase() + t * stride`. Passed to `gdsp_render` as
    /// `synthOffsets` with `offsetStride: stride`.
    @inline(__always)
    func synthBase() -> UnsafePointer<Double> {
        UnsafePointer(storage + ModTarget.count)
    }

    /// Read-only view of one track's FX row; `.zero` for an invalid track.
    @inline(__always)
    func modulation(track: Int) -> FXModulation {
        guard track >= 0, track < trackCount else { return .zero }
        return FXModulation(storage: UnsafePointer(storage + track * stride))
    }
}

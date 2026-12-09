import Foundation
import Accelerate
import GroovyDSP

/// Per-track LFO offsets in normalised knob space (bipolar). Each row is
/// `stride` doubles: one per `ModTarget` (the FX / mix region, viewed by
/// `FXModulation`), then `synthSlotCount` synth-parameter slots in the
/// track engine's GroovyDSP slot order (the synth region, handed to the
/// voice pool via `synthBase()` with row stride `stride`). Allocated once
/// by `SequencerEngine`; the render callback zeroes it, accumulates every
/// enabled binding into it, and hands each track's FX row to the FX chain.
///
/// Each track's synth region is tagged with the GroovyDSP engine its slots
/// were resolved for (`synthEngines()`, B2 ruling J): NONE until a synth
/// offset is added, `mixedEngine` if bindings resolved for two engines
/// land on one row in the same block (only possible for the block in
/// which an engine switch's re-resolved bindings are half picked up). The
/// voice pool applies a row only to voices of its tagged engine.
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
    /// Synth-row engine tags; at least GDSP_MAX_TRACKS entries so
    /// `gdsp_render` can always read a full array.
    private let tagCount: Int
    private let tags: UnsafeMutablePointer<Int32>

    /// Tag of a row that received offsets resolved for two different
    /// engines in one block; matches no engine, so the row is ignored.
    static let mixedEngine: Int32 = -1

    init(trackCount: Int) {
        self.trackCount = max(0, trackCount)
        stride = ModTarget.count + Self.synthSlotCount
        slotCount = self.trackCount * stride
        storage = UnsafeMutablePointer<Double>.allocate(capacity: max(1, slotCount))
        storage.initialize(repeating: 0, count: max(1, slotCount))
        tagCount = max(self.trackCount, Int(GDSP_MAX_TRACKS))
        tags = UnsafeMutablePointer<Int32>.allocate(capacity: tagCount)
        tags.initialize(repeating: Int32(GDSP_ENGINE_NONE), count: tagCount)
    }

    deinit {
        storage.deinitialize(count: max(1, slotCount))
        storage.deallocate()
        tags.deinitialize(count: tagCount)
        tags.deallocate()
    }

    func zero() {
        vDSP_vclrD(storage, 1, vDSP_Length(slotCount))
        tags.update(repeating: Int32(GDSP_ENGINE_NONE), count: tagCount)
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

    /// Accumulate into synth slot `slot` of `track`, resolved for GroovyDSP
    /// engine `engine`, and tag the row with it (`mixedEngine` when the
    /// row already carries another engine); out-of-range is a no-op.
    @inline(__always)
    func addSynth(_ v: Double, track: Int, slot: Int, engine: Int32) {
        guard track >= 0, track < trackCount, slot >= 0, slot < Self.synthSlotCount else { return }
        storage[track * stride + ModTarget.count + slot] += v
        let tag = tags[track]
        if tag == Int32(GDSP_ENGINE_NONE) {
            tags[track] = engine
        } else if tag != engine {
            tags[track] = Self.mixedEngine
        }
    }

    /// The engine tag of `track`'s synth row (NONE for an invalid track).
    @inline(__always)
    func synthEngine(track: Int) -> Int32 {
        guard track >= 0, track < tagCount else { return Int32(GDSP_ENGINE_NONE) }
        return tags[track]
    }

    /// Per-track synth-row engine tags, at least GDSP_MAX_TRACKS entries.
    /// Passed to `gdsp_render` as `offsetEngines`.
    @inline(__always)
    func synthEngines() -> UnsafePointer<Int32> {
        UnsafePointer(tags)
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

    /// Add every trigger envelope's block-rate FX route (crush, stutter,
    /// delay, reverb, LEVEL, PAN, PAN SPREAD; not the four filter targets,
    /// which C++ follows per sub-block, nor synth slots) as `amount x block
    /// peak` into the FX region (plan ruling 11). Call after
    /// `StreamingVoices.prepareBlock` and before `computeMixRamps`.
    /// Audio-thread safe: one C call, no allocation.
    @inline(__always)
    func addEnvelopeFX(from streaming: StreamingVoices) {
        streaming.addEnvelopeOffsets(into: storage, stride: stride, synthBase: ModTarget.count,
                                     trackCount: trackCount, mask: Int32(GDSP_ENV_ADD_FX))
    }

    /// Start of `track`'s FX row (`ModTarget.count` doubles, indexed by
    /// `ModTarget.index`), for the C++ track-FX chain; nil for an invalid
    /// track. Valid while this table is alive.
    @inline(__always)
    func fxRow(track: Int) -> UnsafePointer<Double>? {
        guard track >= 0, track < trackCount else { return nil }
        return UnsafePointer(storage + track * stride)
    }

    /// Read-only view of one track's FX row; `.zero` for an invalid track.
    @inline(__always)
    func modulation(track: Int) -> FXModulation {
        guard track >= 0, track < trackCount else { return .zero }
        return FXModulation(storage: UnsafePointer(storage + track * stride))
    }
}

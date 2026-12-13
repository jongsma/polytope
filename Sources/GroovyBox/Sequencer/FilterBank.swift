import Foundation
import GroovyDSP

/// Swift owner of a GroovyDSP filter bank: one stereo filter per track
/// plus the master (`masterChannel`). `process` is audio-thread safe (no
/// allocation, no locks); `reset` / `resetAll` are not.
final class FilterBank: @unchecked Sendable {
    static let channelCount = Int(GDSP_FILTER_CHANNELS)
    static let masterChannel = Int(GDSP_MAX_TRACKS)

    /// The `GDSPFilterBank *` (opaque in Swift).
    let handle: OpaquePointer
    /// The object that owns `handle` for a borrowed bank (kept alive for
    /// as long as this bank); nil when this bank owns it.
    private let owner: AnyObject?

    init(sampleRate: Int) {
        handle = gdsp_filter_create(Int32(sampleRate))
        owner = nil
    }

    /// A bank owned by someone else (the C++ track-FX chain's,
    /// `gdsp_fx_filter_bank`): no destroy here; `owner` is retained so the
    /// handle stays valid while this bank lives.
    init(borrowing handle: OpaquePointer, owner: AnyObject) {
        self.handle = handle
        self.owner = owner
    }

    deinit {
        if owner == nil { gdsp_filter_destroy(handle) }
    }

    /// Filters `count` samples of `left` / `right` in place.
    func process(channel: Int, left: inout [Float], right: inout [Float], count: Int,
                 params: GDSPFilterParams) {
        var p = params
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_filter_process(handle, Int32(channel), l.baseAddress, r.baseAddress,
                                    Int32(min(count, l.count, r.count)), &p)
            }
        }
    }

    /// `process` with trigger envelopes on the track's filter targets
    /// (`gdsp_filter_process_env`): sub-blocks of at most 32 samples while
    /// an envelope routed to `track`'s filter is non-zero this block, else
    /// exactly `process`. `norm` is FREQ, RES, DRIVE, BASS as knob
    /// positions with the LFO offsets (`gdsp_fx_filter_targets`' `norm4`).
    /// Audio thread, after `streaming.prepareBlock`.
    func processEnv(channel: Int, left: inout [Float], right: inout [Float], count: Int,
                    params: GDSPFilterParams, norm: (Float, Float, Float, Float),
                    streaming: StreamingVoices, track: Int) {
        var p = params
        var n = norm
        withUnsafePointer(to: &n) { np in
            np.withMemoryRebound(to: Float.self, capacity: 4) { norms in
                left.withUnsafeMutableBufferPointer { l in
                    right.withUnsafeMutableBufferPointer { r in
                        gdsp_filter_process_env(handle, Int32(channel), l.baseAddress, r.baseAddress,
                                                Int32(min(count, l.count, r.count)), &p, norms,
                                                streaming.handle, Int32(clamping: track))
                    }
                }
            }
        }
    }

    /// Setup only: `channel` primes itself, with no ramp, to the targets of
    /// the first call it processes (envelopes included; RING OUT).
    func armPrime(channel: Int) { gdsp_filter_arm_prime(handle, Int32(channel)) }

    /// Starts `channel` already at `params`, with no fade-in (export).
    func prime(channel: Int, params: GDSPFilterParams) {
        var p = params
        gdsp_filter_prime(handle, Int32(channel), &p)
    }

    func reset(channel: Int) { gdsp_filter_reset(handle, Int32(channel)) }

    func resetAll() {
        for c in 0..<Self.channelCount { reset(channel: c) }
    }
}

extension FilterBank {
    /// Re-primes every track channel to the targets of `controls` under
    /// `modulation` (nil for a row with no offset, as the callback passes
    /// it), so the next block starts on the modulated cutoff with no ramp.
    /// A channel in `armed` (an envelope moves its filter) is armed
    /// instead: it primes itself to the targets of the first sub-block it
    /// processes, envelopes included. The master channel (no LFO path) is
    /// left alone. Setup only (RING OUT export, Play from a song row).
    func primeTracks(controls: [FXControls], modulation: ModOffsetTable, armed: Set<Int> = []) {
        for t in controls.indices where t < Int(GDSP_MAX_TRACKS) {
            if armed.contains(t) {
                armPrime(channel: t)
                continue
            }
            let row = modulation.modulation(track: t)
            prime(channel: t, params: FXProcessor.filterParams(
                controls: controls[t], modulation: row.hasAnyOffset ? row : nil))
        }
    }
}

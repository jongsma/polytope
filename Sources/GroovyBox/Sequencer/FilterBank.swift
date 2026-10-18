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

    init(sampleRate: Int) {
        handle = gdsp_filter_create(Int32(sampleRate))
    }

    deinit { gdsp_filter_destroy(handle) }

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

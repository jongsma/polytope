import AudioToolbox
import Foundation
import GroovyDSP

/// The master-output tap for live recording: a thin wrapper over the C++
/// `GDSPRecorder` ring (GroovyDSP). The render callback calls `capture`
/// with the final output buffer; the writer queue (`LiveRecorder`) makes
/// every other call. One producer thread, one consumer thread.
///
/// The ring and the handle live as long as the engine, so a take outlives
/// transport stop and start.
final class RecordingTap: @unchecked Sendable {
    /// 2^19 frames: about 11.9 s at 44.1 kHz.
    static let defaultCapacityFrames: Int32 = 1 << 19

    let handle: OpaquePointer

    init(capacityFrames: Int32 = defaultCapacityFrames) {
        handle = gdsp_rec_create(capacityFrames)
    }

    deinit {
        gdsp_rec_destroy(handle)
    }

    // MARK: Producer (audio thread)

    /// Copy one output block into the ring (times the master gain) while a
    /// take is requested. Glue only: no allocation, lock or Swift runtime
    /// call; a buffer list without two channels is ignored.
    @inline(__always)
    func capture(_ buffer: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
        guard buffer.pointee.mNumberBuffers >= 2 else { return }
        let bufs = UnsafeMutableAudioBufferListPointer(buffer)
        guard let l = bufs[0].mData?.assumingMemoryBound(to: Float.self),
              let r = bufs[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        gdsp_rec_capture(handle, l, r, Int32(truncatingIfNeeded: frameCount))
    }

    // MARK: Control (writer queue)

    func setGain(_ gain: Float) { gdsp_rec_set_gain(handle, gain) }
    func request(_ on: Bool) { gdsp_rec_request(handle, on ? 1 : 0) }
    var isRequested: Bool { gdsp_rec_requested(handle) != 0 }
    /// Stops the callback has acknowledged. Only the tap tests read it:
    /// `LiveRecorder` cuts takes at the write counter instead.
    var stopAcks: Int32 { gdsp_rec_stop_acks(handle) }
    var overflowed: Bool { gdsp_rec_overflowed(handle) != 0 }
    func clearOverflow() { gdsp_rec_clear_overflow(handle) }

    // MARK: Consumer (writer queue)

    var capacity: Int { Int(gdsp_rec_capacity(handle)) }
    var available: Int { Int(gdsp_rec_available(handle)) }
    var writeCounter: UInt32 { gdsp_rec_write_counter(handle) }
    var readCounter: UInt32 { gdsp_rec_read_counter(handle) }

    /// Copy up to `maxFrames` frames out of the ring; returns the count.
    func read(intoLeft left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
              maxFrames: Int) -> Int {
        Int(gdsp_rec_read(handle, left, right, Int32(clamping: maxFrames)))
    }

    /// Drop everything unread.
    func discard() { gdsp_rec_discard(handle) }

    /// Frames accepted into the ring since create (tests).
    var capturedFrames: Int64 { gdsp_rec_captured_frames(handle) }
}

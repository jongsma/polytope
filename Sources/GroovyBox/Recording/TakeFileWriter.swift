import Foundation

/// The file format of a live-recording take: 24-bit stereo PCM at 44.1 kHz.
enum RecordingFileFormat: String, CaseIterable, Sendable {
    case wav, aiff

    var fileExtension: String {
        switch self {
        case .wav: return "wav"
        case .aiff: return "aiff"
        }
    }

    var title: String {
        switch self {
        case .wav: return "WAV"
        case .aiff: return "AIFF"
        }
    }
}

/// Where a take's audio goes: the writer queue appends, syncs the header
/// now and then, and finishes once.
protocol TakeSink: AnyObject {
    func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) throws
    func syncHeader() throws
    func finish() throws
}

/// A plain streaming 24-bit stereo 44.1 kHz WAV / AIFF writer for live
/// takes. The header is written with zero sizes at init; `syncHeader`
/// patches the sizes in place (`pwrite`), so a take whose app crashes is
/// readable up to the last patch (the page cache survives a process
/// crash). Not thread-safe: one queue owns it.
final class TakeFileWriter: TakeSink {
    enum Failure: Error, Equatable {
        /// The take reached the 32-bit header size limit (about 4 GB).
        case sizeLimitReached
    }

    /// The largest data chunk both 32-bit headers can describe, in whole
    /// 6-byte frames (about 4 h 30 min): the RIFF / FORM size, which counts
    /// the data plus the header after its first 8 bytes, must fit in 32
    /// bits for the larger (68-byte WAV) header.
    static let defaultMaxDataBytes: UInt64 = (UInt64(UInt32.max) - 68) / 6 * 6
    /// Header lengths: WAV with WAVE_FORMAT_EXTENSIBLE, and AIFF.
    static let wavHeaderBytes = 68
    static let aiffHeaderBytes = 54
    /// Frames packed per write; larger appends are split.
    static let maxChunkFrames = 8192
    static let bytesPerFrame = 6
    static let sampleRate: UInt32 = 44_100

    /// The 24-bit quantisation shared with `AudioExporter`: clamp to
    /// [-1, 1], scale by 2^23 - 1, truncate.
    @inline(__always)
    static func int24(_ x: Float) -> Int32 {
        Int32(max(-1, min(1, x)) * 8388607)
    }

    let url: URL
    let format: RecordingFileFormat
    let maxDataBytes: UInt64
    private(set) var framesWritten = 0
    private let handle: FileHandle
    private let pack: UnsafeMutablePointer<UInt8>
    private var finished = false
    private var closed = false

    private var dataBytes: UInt64 { UInt64(framesWritten) * UInt64(Self.bytesPerFrame) }

    convenience init(url: URL, format: RecordingFileFormat, maxDataBytes: UInt64 = TakeFileWriter.defaultMaxDataBytes) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try self.init(url: url, handle: handle, format: format, maxDataBytes: maxDataBytes)
    }

    /// Takes ownership of `handle`: it is closed on a throw, by `finish`,
    /// or at deinit. Internal so a test can inject a failing handle.
    init(url: URL, handle: FileHandle, format: RecordingFileFormat,
         maxDataBytes: UInt64 = TakeFileWriter.defaultMaxDataBytes) throws {
        self.url = url
        self.format = format
        self.maxDataBytes = maxDataBytes / UInt64(Self.bytesPerFrame) * UInt64(Self.bytesPerFrame)
        self.handle = handle
        pack = .allocate(capacity: Self.maxChunkFrames * Self.bytesPerFrame)
        do {
            try handle.write(contentsOf: Self.header(format: format, frames: 0))
        } catch {
            // Every stored property is set, so Swift runs deinit after this
            // throw: deinit frees `pack`, and `closed` stops a second close.
            try? handle.close()
            closed = true
            throw error
        }
    }

    deinit {
        if !closed { try? handle.close() }
        pack.deallocate()
    }

    /// Append `frames` frames. Writes up to the size limit, then throws
    /// `Failure.sizeLimitReached`; I/O errors are thrown as they come.
    func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) throws {
        precondition(!finished, "append after finish")
        let room = Int((maxDataBytes - min(maxDataBytes, dataBytes)) / UInt64(Self.bytesPerFrame))
        let total = min(frames, room)
        var done = 0
        while done < total {
            let n = min(Self.maxChunkFrames, total - done)
            packFrames(left: left + done, right: right + done, frames: n)
            try handle.write(contentsOf: UnsafeRawBufferPointer(start: pack, count: n * Self.bytesPerFrame))
            framesWritten += n
            done += n
        }
        if frames > room { throw Failure.sizeLimitReached }
    }

    /// Patch the header's sizes to the frames written so far.
    func syncHeader() throws {
        guard !closed else { return }
        let fd = handle.fileDescriptor
        let data = UInt32(truncatingIfNeeded: dataBytes)
        switch format {
        case .wav:
            try Self.patch(fd, offset: 4, value: (60 &+ data).littleEndian)
            try Self.patch(fd, offset: 64, value: data.littleEndian)
        case .aiff:
            try Self.patch(fd, offset: 4, value: (46 &+ data).bigEndian)
            try Self.patch(fd, offset: 22, value: UInt32(truncatingIfNeeded: framesWritten).bigEndian)
            try Self.patch(fd, offset: 42, value: (8 &+ data).bigEndian)
        }
    }

    /// Patch the sizes and close the file. Idempotent.
    func finish() throws {
        guard !finished else { return }
        finished = true
        defer {
            if !closed { try? handle.close(); closed = true }
        }
        try syncHeader()
        try handle.close()
        closed = true
    }

    // MARK: - Private

    private func packFrames(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) {
        var p = pack
        let bigEndian = format == .aiff
        for i in 0..<frames {
            Self.store(Self.int24(left[i]), at: p, bigEndian: bigEndian)
            Self.store(Self.int24(right[i]), at: p + 3, bigEndian: bigEndian)
            p += 6
        }
    }

    @inline(__always)
    private static func store(_ v: Int32, at p: UnsafeMutablePointer<UInt8>, bigEndian: Bool) {
        let b0 = UInt8(truncatingIfNeeded: v), b1 = UInt8(truncatingIfNeeded: v >> 8)
        let b2 = UInt8(truncatingIfNeeded: v >> 16)
        if bigEndian {
            p[0] = b2; p[1] = b1; p[2] = b0
        } else {
            p[0] = b0; p[1] = b1; p[2] = b2
        }
    }

    private static func patch(_ fd: Int32, offset: off_t, value: UInt32) throws {
        var v = value
        let n = withUnsafeBytes(of: &v) { pwrite(fd, $0.baseAddress, 4, offset) }
        if n != 4 {
            let code = n < 0 ? errno : EIO
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    /// The file header for `frames` frames of 24-bit stereo at 44.1 kHz.
    static func header(format: RecordingFileFormat, frames: Int) -> Data {
        let data = UInt32(frames * bytesPerFrame)
        var d = Data()
        func tag(_ s: String) { d.append(contentsOf: Array(s.utf8)) }
        func le32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func be32(_ v: UInt32) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        func be16(_ v: UInt16) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        switch format {
        case .wav:
            // WAVE_FORMAT_EXTENSIBLE: the format Microsoft specifies for
            // more than 16 bits (front left / right, the PCM subformat).
            tag("RIFF"); le32(60 + data); tag("WAVE")
            tag("fmt "); le32(40)
            le16(0xFFFE)                              // WAVE_FORMAT_EXTENSIBLE
            le16(2)                                   // channels
            le32(sampleRate)
            le32(sampleRate * UInt32(bytesPerFrame))  // byte rate 264 600
            le16(UInt16(bytesPerFrame))               // block align
            le16(24)                                  // bits per sample
            le16(22)                                  // extension size
            le16(24)                                  // valid bits
            le32(0x3)                                 // channel mask: front left, front right
            // KSDATAFORMAT_SUBTYPE_PCM 00000001-0000-0010-8000-00AA00389B71
            d.append(contentsOf: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
                                  0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
            tag("data"); le32(data)
        case .aiff:
            tag("FORM"); be32(46 + data); tag("AIFF")
            tag("COMM"); be32(18)
            be16(2)                                   // channels
            be32(UInt32(frames))                      // numSampleFrames
            be16(24)                                  // bits
            d.append(contentsOf: [0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0])  // 44 100, 80-bit extended
            tag("SSND"); be32(8 + data)
            be32(0); be32(0)                          // offset, block size
        }
        return d
    }
}

import Testing
import Foundation
import AVFoundation
import CryptoKit
@testable import GroovyBox

/// The live-recording take writer and take names
/// (`docs/plans/2026-11-04-live-recording-plan.md` Task 2).
@Suite("Take writer")
struct TakeWriterTests {

    /// A fresh temporary folder; the caller removes it.
    static func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TakeWriterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A 1 kHz sine at 0.5 (right a quarter period later) of `frames` frames.
    static func sine(frames: Int, offset: Int = 0) -> (l: [Float], r: [Float]) {
        let w = 2 * Float.pi * 1000 / 44_100
        let l = (0..<frames).map { 0.5 * sin(w * Float($0 + offset)) }
        let r = (0..<frames).map { 0.5 * cos(w * Float($0 + offset)) }
        return (l, r)
    }

    static func append(_ w: TakeFileWriter, _ l: ArraySlice<Float>, _ r: ArraySlice<Float>) throws {
        let l = Array(l), r = Array(r)
        try l.withUnsafeBufferPointer { lp in
            try r.withUnsafeBufferPointer { rp in
                try w.append(left: lp.baseAddress!, right: rp.baseAddress!, frames: l.count)
            }
        }
    }

    /// Every frame of a file, as floats.
    static func readBack(_ url: URL) throws -> (l: [Float], r: [Float], file: AVAudioFile) {
        let file = try AVAudioFile(forReading: url)
        let n = AVAudioFrameCount(file.length)
        let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: max(n, 1))!
        if n > 0 { try file.read(into: buf, frameCount: n) }
        let count = Int(buf.frameLength)
        let l = Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: count))
        let r = Array(UnsafeBufferPointer(start: buf.floatChannelData![1], count: count))
        return (l, r, file)
    }

    static func int24(read v: Float) -> Int32 { Int32((v * 8_388_608).rounded()) }

    @Test("writes a valid 24-bit WAV and AIFF", arguments: [RecordingFileFormat.wav, .aiff])
    func writesValidWAVAndAIFF(format: RecordingFileFormat) throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Take.\(format.fileExtension)")
        let (l, r) = Self.sine(frames: 10_000)
        let w = try TakeFileWriter(url: url, format: format)
        try Self.append(w, l[0..<3000], r[0..<3000])
        try Self.append(w, l[3000..<6000], r[3000..<6000])
        try Self.append(w, l[6000..<10_000], r[6000..<10_000])
        #expect(w.framesWritten == 10_000)
        try w.finish()
        try w.finish()   // idempotent

        let back = try Self.readBack(url)
        #expect(back.file.length == 10_000)
        #expect(back.file.fileFormat.sampleRate == 44_100)
        #expect(back.file.fileFormat.channelCount == 2)
        #expect(back.file.fileFormat.streamDescription.pointee.mBitsPerChannel == 24)

        let bytes = try Data(contentsOf: url)
        let tags = (String(decoding: bytes[0..<4], as: UTF8.self), String(decoding: bytes[8..<12], as: UTF8.self))
        if format == .wav {
            #expect(tags == ("RIFF", "WAVE"))
            #expect(bytes.count == 68 + 60_000)
            // WAVE_FORMAT_EXTENSIBLE, 24 valid bits, front L / R, PCM subformat.
            #expect(bytes[20] == 0xFE && bytes[21] == 0xFF)
            #expect(bytes[36] == 22 && bytes[38] == 24 && bytes[40] == 3)
            #expect(Array(bytes[44..<60]) == [0x01, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71])
            #expect(String(decoding: bytes[60..<64], as: UTF8.self) == "data")
            #expect(bytes[64..<68].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } == 60_000)
            #expect(bytes[4..<8].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } == 60 + 60_000)
        } else {
            #expect(tags == ("FORM", "AIFF"))
            #expect(bytes.count == 54 + 60_000)
        }
        var mismatches = 0
        for i in 0..<10_000 {
            if Self.int24(read: back.l[i]) != TakeFileWriter.int24(l[i]) { mismatches += 1 }
            if Self.int24(read: back.r[i]) != TakeFileWriter.int24(r[i]) { mismatches += 1 }
        }
        #expect(mismatches == 0)
    }

    @Test("an append larger than the pack chunk is split")
    func appendLargerThanTheChunk() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Big.wav")
        let (l, r) = Self.sine(frames: 20_000)
        let w = try TakeFileWriter(url: url, format: .wav)
        try Self.append(w, l[...], r[...])
        try w.finish()
        let back = try Self.readBack(url)
        #expect(back.file.length == 20_000)
        #expect(Self.int24(read: back.l[19_999]) == TakeFileWriter.int24(l[19_999]))
        #expect(Self.int24(read: back.r[8192]) == TakeFileWriter.int24(r[8192]))
    }

    @Test("an unfinished take is readable up to its last header sync",
          arguments: [RecordingFileFormat.wav, .aiff])
    func unfinishedTakeIsReadable(format: RecordingFileFormat) throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Crash.\(format.fileExtension)")
        let (l, r) = Self.sine(frames: 13_000)
        let w = try TakeFileWriter(url: url, format: format)
        try Self.append(w, l[0..<10_000], r[0..<10_000])
        try w.syncHeader()
        try Self.append(w, l[10_000...], r[10_000...])
        // Never finished: the writer stays open, as in a crash.
        let back = try Self.readBack(url)
        #expect(back.file.length >= 10_000)
        withExtendedLifetime(w) {}
    }

    /// The header write throws after every stored property is set, so
    /// Swift runs deinit; the catch must not free `pack` a second time.
    /// A read-only descriptor makes the header write fail with EBADF (a
    /// closed one could be reused by another test's file meanwhile).
    @Test("a failing header write throws without a double free",
          arguments: [RecordingFileFormat.wav, .aiff])
    func headerWriteFailureThrowsWithoutCrash(format: RecordingFileFormat) throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Take.\(format.fileExtension)")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let fd = open(url.path, O_RDONLY)
        try #require(fd >= 0)
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        #expect(throws: (any Error).self) {
            _ = try TakeFileWriter(url: url, handle: handle, format: format)
        }
    }

    @Test("the writer stops at its size limit")
    func stopsAtTheSizeLimit() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Limit.wav")
        let (l, r) = Self.sine(frames: 1200)
        let w = try TakeFileWriter(url: url, format: .wav, maxDataBytes: 6 * 1000)
        try Self.append(w, l[0..<600], r[0..<600])
        #expect(throws: TakeFileWriter.Failure.sizeLimitReached) {
            try Self.append(w, l[600..<1200], r[600..<1200])
        }
        #expect(w.framesWritten == 1000)
        try w.finish()
        let back = try Self.readBack(url)
        #expect(back.file.length == 1000)
    }

    @Test("the default size limit is whole frames under 4 GB")
    func defaultSizeLimit() {
        #expect(TakeFileWriter.defaultMaxDataBytes % 6 == 0)
        // The RIFF size (data + 60) and the FORM size (data + 46) fit in 32 bits.
        #expect(TakeFileWriter.defaultMaxDataBytes + 60 <= UInt64(UInt32.max))
        #expect(TakeFileWriter.defaultMaxDataBytes + 68 + 6 > UInt64(UInt32.max))
    }

    /// A fixed buffer with values over full scale, at the rails and between
    /// quantisation steps.
    static func exportBuffer() -> StereoBuffer {
        let n = 2000
        let l = (0..<n).map { i -> Float in 1.3 * sin(Float(i) * 0.013) }
        let r = (0..<n).map { i -> Float in
            switch i % 7 {
            case 0: return 1
            case 1: return -1
            case 2: return Float(i) / 3000 - 0.4
            default: return 0.9 * cos(Float(i) * 0.031) }
        }
        return StereoBuffer(left: l, right: r)
    }

    static func sha256(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    @Test("24-bit export quantisation is unchanged by the shared int24")
    func exportQuantisationUnchanged() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let wav = folder.appendingPathComponent("Export.wav")
        let aiff = folder.appendingPathComponent("Export.aiff")
        try AudioExporter.write(buffer: Self.exportBuffer(), to: wav, format: .wav24)
        try AudioExporter.write(buffer: Self.exportBuffer(), to: aiff, format: .aiff24)
        // Hashes recorded with the exporter before the refactor.
        #expect(try Self.sha256(wav) == "e96af102d1049f6a5c58192dc8291991897e4ea888730d34fd8328f51d6a7eb0")
        #expect(try Self.sha256(aiff) == "5bbff25b0089e3ec1712ef2f5963248b612d8cadc9da8d8f316882a2bafa95e5")
    }

    @Test("int24 truncates exactly as the exporter always did")
    func int24Quantisation() {
        #expect(TakeFileWriter.int24(1) == 8_388_607)
        #expect(TakeFileWriter.int24(-1) == -8_388_607)
        #expect(TakeFileWriter.int24(2) == 8_388_607)
        #expect(TakeFileWriter.int24(-3) == -8_388_607)
        #expect(TakeFileWriter.int24(0.5) == 4_194_303)
        #expect(TakeFileWriter.int24(-0.5) == -4_194_303)
        #expect(TakeFileWriter.int24(0) == 0)
    }

    // MARK: - Names

    static func takeDate() -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4,
                                                   hour: 21, minute: 30, second: 15))!
    }

    @Test("the base name follows the prefix, preset and date settings")
    func baseNameFollowsTheSettings() {
        let d = Self.takeDate()
        func name(_ prefix: String, _ preset: String?, _ include: Bool, _ f: RecordingDateFormat) -> String {
            TakeNaming.baseName(prefix: prefix, presetName: preset, includePreset: include, date: d, format: f)
        }
        #expect(name("Polytope", "Night Drive", true, .dashed) == "Polytope Night Drive 2026-11-04 21.30.15")
        #expect(name("Polytope", "Night Drive", false, .dashed) == "Polytope 2026-11-04 21.30.15")
        #expect(name("Polytope", nil, true, .dashed) == "Polytope 2026-11-04 21.30.15")
        #expect(name("Polytope", "Night Drive", true, .compact) == "Polytope Night Drive 20261104-213015")
        #expect(name("Polytope", "Night Drive", true, .dayFirst) == "Polytope Night Drive 04-11-2026 21.30")
        #expect(name("", "Night Drive", true, .dashed) == "Night Drive 2026-11-04 21.30.15")
    }

    @Test("date formats and file formats have their fixed strings")
    func formatStrings() {
        #expect(RecordingDateFormat.dashed.pattern == "yyyy-MM-dd HH.mm.ss")
        #expect(RecordingDateFormat.compact.pattern == "yyyyMMdd-HHmmss")
        #expect(RecordingDateFormat.dayFirst.pattern == "dd-MM-yyyy HH.mm")
        #expect(RecordingFileFormat.wav.fileExtension == "wav")
        #expect(RecordingFileFormat.aiff.fileExtension == "aiff")
        #expect(RecordingFileFormat.wav.title == "WAV")
        #expect(RecordingFileFormat.aiff.title == "AIFF")
    }

    @Test("preset names are sanitised for file names")
    func presetNameIsSanitised() {
        #expect(TakeNaming.sanitised("A/B: test") == "A-B- test")
        #expect(TakeNaming.sanitised("  .hidden  name ") == "hidden name")
        #expect(TakeNaming.sanitised("   ") == "")
        let d = Self.takeDate()
        #expect(TakeNaming.baseName(prefix: "Polytope", presetName: "   ", includePreset: true,
                                    date: d, format: .dashed) == "Polytope 2026-11-04 21.30.15")
        #expect(TakeNaming.baseName(prefix: "Polytope", presetName: "A/B: test", includePreset: true,
                                    date: d, format: .dashed) == "Polytope A-B- test 2026-11-04 21.30.15")
    }

    @Test("a name clash appends a number")
    func clashAppendsANumber() throws {
        let folder = try Self.tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fm = FileManager.default
        let first = TakeNaming.uniqueURL(folder: folder, baseName: "Take", fileExtension: "wav")
        #expect(first.lastPathComponent == "Take.wav")
        fm.createFile(atPath: first.path, contents: Data())
        let second = TakeNaming.uniqueURL(folder: folder, baseName: "Take", fileExtension: "wav")
        #expect(second.lastPathComponent == "Take 2.wav")
        fm.createFile(atPath: second.path, contents: Data())
        #expect(TakeNaming.uniqueURL(folder: folder, baseName: "Take", fileExtension: "wav")
            .lastPathComponent == "Take 3.wav")
        fm.createFile(atPath: folder.appendingPathComponent("Other.aiff").path, contents: Data())
        #expect(TakeNaming.uniqueURL(folder: folder, baseName: "Other", fileExtension: "wav")
            .lastPathComponent == "Other.wav")
    }
}

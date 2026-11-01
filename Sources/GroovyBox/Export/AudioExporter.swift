import AVFoundation
import Foundation

struct StereoBuffer {
    var left: [Float]
    var right: [Float]
    var name: String = ""
}

enum AudioExportFormat {
    case wav16
    case wav24
    case aiff16
    case aiff24

    var fileType: AudioFileTypeID {
        switch self {
        case .wav16, .wav24: return kAudioFileWAVEType
        case .aiff16, .aiff24: return kAudioFileAIFFType
        }
    }

    var bitsPerChannel: UInt32 {
        switch self {
        case .wav16, .aiff16: return 16
        case .wav24, .aiff24: return 24
        }
    }

    var fileExtension: String {
        switch self {
        case .wav16, .wav24: return "wav"
        case .aiff16, .aiff24: return "aiff"
        }
    }
}

/// Writes export buffers to WAV / AIFF. Rendering is `OfflineRender`.
enum AudioExporter {
    /// Write a stereo buffer to a WAV or AIFF file.
    static func write(buffer: StereoBuffer, to url: URL, format: AudioExportFormat) throws {
        let sr = Double(Const.sampleRate)
        let n = buffer.left.count

        var asbd = AudioStreamBasicDescription(
            mSampleRate: sr,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: format.fileType == kAudioFileAIFFType
                ? (kAudioFormatFlagIsBigEndian | kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked)
                : (kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked),
            mBytesPerPacket: UInt32(2 * format.bitsPerChannel / 8),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(2 * format.bitsPerChannel / 8),
            mChannelsPerFrame: 2,
            mBitsPerChannel: format.bitsPerChannel,
            mReserved: 0
        )

        var audioFile: AudioFileID?
        var status = AudioFileCreateWithURL(url as CFURL, format.fileType, &asbd, .eraseFile, &audioFile)
        guard status == noErr, let file = audioFile else {
            throw NSError(domain: "AudioExporter", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to create audio file"])
        }
        defer { AudioFileClose(file) }

        // Interleave L/R
        let bytesPerSample = Int(format.bitsPerChannel / 8)
        var data = Data(count: n * 2 * bytesPerSample)

        data.withUnsafeMutableBytes { rawBuffer in
            let ptr = rawBuffer.baseAddress!
            for i in 0..<n {
                let leftClamped = max(-1, min(1, buffer.left[i]))
                let rightClamped = max(-1, min(1, buffer.right[i]))

                if format.bitsPerChannel == 16 {
                    let lVal = Int16(leftClamped * 32767)
                    let rVal = Int16(rightClamped * 32767)
                    if format.fileType == kAudioFileAIFFType {
                        (ptr + i * 4).storeBytes(of: lVal.bigEndian, as: Int16.self)
                        (ptr + i * 4 + 2).storeBytes(of: rVal.bigEndian, as: Int16.self)
                    } else {
                        (ptr + i * 4).storeBytes(of: lVal.littleEndian, as: Int16.self)
                        (ptr + i * 4 + 2).storeBytes(of: rVal.littleEndian, as: Int16.self)
                    }
                } else {
                    // 24-bit: pack into 3 bytes
                    let lVal = Int32(leftClamped * 8388607)
                    let rVal = Int32(rightClamped * 8388607)
                    if format.fileType == kAudioFileAIFFType {
                        (ptr + i * 6).storeBytes(of: UInt8((lVal >> 16) & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 1).storeBytes(of: UInt8((lVal >> 8) & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 2).storeBytes(of: UInt8(lVal & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 3).storeBytes(of: UInt8((rVal >> 16) & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 4).storeBytes(of: UInt8((rVal >> 8) & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 5).storeBytes(of: UInt8(rVal & 0xFF), as: UInt8.self)
                    } else {
                        (ptr + i * 6).storeBytes(of: UInt8(lVal & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 1).storeBytes(of: UInt8((lVal >> 8) & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 2).storeBytes(of: UInt8((lVal >> 16) & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 3).storeBytes(of: UInt8(rVal & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 4).storeBytes(of: UInt8((rVal >> 8) & 0xFF), as: UInt8.self)
                        (ptr + i * 6 + 5).storeBytes(of: UInt8((rVal >> 16) & 0xFF), as: UInt8.self)
                    }
                }
            }
        }

        var numBytes = UInt32(data.count)
        status = data.withUnsafeBytes { rawBuffer in
            AudioFileWriteBytes(file, false, 0, &numBytes, rawBuffer.baseAddress!)
        }
        guard status == noErr else {
            throw NSError(domain: "AudioExporter", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to write audio data"])
        }
    }
}

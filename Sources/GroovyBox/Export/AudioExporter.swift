import AVFoundation
import Foundation
import GroovyDSP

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

enum AudioExporter {
    /// Render selected tracks mixed into one stereo buffer. Cached tracks
    /// mix their samples; streamed tracks (Waveguide) render through
    /// `StreamedExport` from `setups` (`StreamingVoices.lastSetups`) with
    /// the synth-parameter LFOs in `lfoConfigs`.
    static func render(
        pattern: SequencerPattern,
        sampleCache: SampleCache,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int,
        setups: [GDSPTrackSetup] = [],
        lfoConfigs: [LFOPersistedConfig] = []
    ) -> StereoBuffer {
        let sr = Const.sampleRate
        let samplesPerStep = Int(round(Double(sr) * 60.0 / pattern.bpm / 4.0))
        let totalSteps = steps * repetitions
        let totalSamples = samplesPerStep * totalSteps

        var left = [Float](repeating: 0, count: totalSamples)
        var right = [Float](repeating: 0, count: totalSamples)

        for rep in 0..<repetitions {
            let repOffset = rep * steps * samplesPerStep
            for step in 0..<steps {
                let stepOffset = repOffset + step * samplesPerStep

                // Apply groove offset
                let grooveIdx = step % pattern.grooveOffsets.count
                let grooveOffset = Int(pattern.grooveOffsets[grooveIdx] * Double(samplesPerStep))

                for trackIdx in trackIndices {
                    guard trackIdx < pattern.tracks.count else { continue }
                    let track = pattern.tracks[trackIdx]
                    if track.muted { continue }
                    if StreamedExport.isStreamed(track) { continue }
                    let stepIdx = step % track.steps.count
                    if !track.steps[stepIdx] { continue }

                    mixStep(track: track, step: step, stepIdx: stepIdx,
                            sampleCache: sampleCache,
                            writeStart: max(0, stepOffset + grooveOffset),
                            left: &left, right: &right)
                }
            }
        }

        // Streamed tracks (not in the cache) render through the stream.
        let streamed = StreamedExport.renderTracks(
            pattern: pattern, setups: setups, lfoConfigs: lfoConfigs,
            trackIndices: trackIndices, steps: steps, repetitions: repetitions,
            sampleRate: sr)
        for idx in trackIndices {
            guard let buf = streamed[idx] else { continue }
            for i in 0..<totalSamples {
                left[i] += buf.l[i]
                right[i] += buf.r[i]
            }
        }

        // Soft clip
        for i in 0..<totalSamples {
            left[i] = tanh(left[i]) * Const.softClipCeiling
            right[i] = tanh(right[i]) * Const.softClipCeiling
        }

        return StereoBuffer(left: left, right: right, name: "mix")
    }

    /// Render selected tracks through the full live FX chain. Caller
    /// provides the engine's existing processor instances; callers are
    /// responsible for pausing audio and resetting processor state
    /// before/after to avoid concurrency with the live render callback.
    /// Mirrors the pass 2-4 pipeline in SequencerCallback: per-track FX,
    /// per-track delay, per-track reverb, sum, master FX, master bus.
    /// Streamed tracks render through `StreamedExport` as in `render`.
    static func renderWithFX(
        pattern: SequencerPattern,
        sampleCache: SampleCache,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int,
        setups: [GDSPTrackSetup] = [],
        lfoConfigs: [LFOPersistedConfig] = [],
        trackFX: inout [FXState],
        trackDelays: [DelayProcessor],
        trackReverbs: [ReverbProcessor],
        masterFX: inout FXState,
        masterBusChain: MasterBusChain,
        sampleRate: Int
    ) -> StereoBuffer {
        let sr = sampleRate
        let samplesPerStep = Int(round(Double(sr) * 60.0 / pattern.bpm / 4.0))
        let totalSteps = steps * repetitions
        let totalSamples = samplesPerStep * totalSteps
        let stepSamples = samplesPerStep

        // Per-track buffers. Dictionary keyed by track index; acceptable
        // perf for offline export.
        var perTrackL: [Int: [Float]] = [:]
        var perTrackR: [Int: [Float]] = [:]
        for idx in trackIndices {
            perTrackL[idx] = [Float](repeating: 0, count: totalSamples)
            perTrackR[idx] = [Float](repeating: 0, count: totalSamples)
        }

        // Voice mixing: same logic as render() but writing to the
        // per-track buffer instead of a shared L/R.
        for rep in 0..<repetitions {
            let repOffset = rep * steps * samplesPerStep
            for step in 0..<steps {
                let stepOffset = repOffset + step * samplesPerStep
                let grooveIdx = step % pattern.grooveOffsets.count
                let grooveOffset = Int(pattern.grooveOffsets[grooveIdx] * Double(samplesPerStep))

                for trackIdx in trackIndices {
                    guard trackIdx < pattern.tracks.count else { continue }
                    let track = pattern.tracks[trackIdx]
                    if track.muted { continue }
                    if StreamedExport.isStreamed(track) { continue }
                    let stepIdx = step % track.steps.count
                    if !track.steps[stepIdx] { continue }

                    mixStep(track: track, step: step, stepIdx: stepIdx,
                            sampleCache: sampleCache,
                            writeStart: max(0, stepOffset + grooveOffset),
                            left: &perTrackL[trackIdx, default: []],
                            right: &perTrackR[trackIdx, default: []])
                }
            }
        }

        // Streamed tracks render through the stream into their buffers.
        let streamed = StreamedExport.renderTracks(
            pattern: pattern, setups: setups, lfoConfigs: lfoConfigs,
            trackIndices: trackIndices, steps: steps, repetitions: repetitions,
            sampleRate: sr)
        for (idx, buf) in streamed {
            perTrackL[idx] = buf.l
            perTrackR[idx] = buf.r
        }

        // Per-track FX chain + sum to master.
        var masterL = [Float](repeating: 0, count: totalSamples)
        var masterR = [Float](repeating: 0, count: totalSamples)

        for trackIdx in trackIndices {
            guard trackIdx < trackFX.count else { continue }
            var trackL = perTrackL[trackIdx]!
            var trackR = perTrackR[trackIdx]!

            FXProcessor.process(left: &trackL, right: &trackR,
                                count: totalSamples,
                                state: &trackFX[trackIdx],
                                stepSamples: stepSamples)

            if trackIdx < trackDelays.count {
                trackDelays[trackIdx].process(left: &trackL, right: &trackR,
                                              frameCount: totalSamples,
                                              sampleRate: sr)
            }
            if trackIdx < trackReverbs.count {
                trackReverbs[trackIdx].process(left: &trackL, right: &trackR,
                                                frameCount: totalSamples,
                                                sampleRate: sr)
            }
            for i in 0..<totalSamples {
                masterL[i] += trackL[i]
                masterR[i] += trackR[i]
            }
        }

        // Master FX (filter/crusher/stutter).
        FXProcessor.process(left: &masterL, right: &masterR,
                            count: totalSamples, state: &masterFX,
                            stepSamples: stepSamples)

        // Master bus chain (dynamics + tape + sat + valve + bus + limiter).
        masterBusChain.process(left: &masterL, right: &masterR,
                               frameCount: totalSamples, sampleRate: sr)

        // Soft clip (matches AudioExporter.render).
        for i in 0..<totalSamples {
            masterL[i] = tanh(masterL[i]) * Const.softClipCeiling
            masterR[i] = tanh(masterR[i]) * Const.softClipCeiling
        }

        return StereoBuffer(left: masterL, right: masterR, name: "mix")
    }

    /// Mix one active step of `track` into `left` / `right`, writing from
    /// `writeStart` up to the buffer end. Single-stem tracks play at
    /// `track.pan`. Multi-stem tracks play stem A
    /// with the plain sample at -panSpread and stem B with the
    /// timbre-drifted sample at +panSpread, exactly as the live callback
    /// does (coincident hits sum two voices; no stem active, no sound).
    private static func mixStep(
        track: TrackState,
        step: Int,
        stepIdx: Int,
        sampleCache: SampleCache,
        writeStart: Int,
        left: inout [Float],
        right: inout [Float]
    ) {
        func lookup(drifted: Bool) -> SampleRef? {
            if track.engine.isTonal {
                let note = track.notes[step % track.notes.count]
                return sampleCache.tonalHitSample(for: track.name, note: note, drifted: drifted)
            }
            return sampleCache.hitSample(for: track.name, drifted: drifted)
        }
        guard let plain = lookup(drifted: false) else { return }
        let velocity = track.velocities[stepIdx]

        func write(_ sample: SampleRef, pan: Float) {
            let leftGain = min(1.0, 1.0 - pan) * velocity * track.gain
            let rightGain = min(1.0, 1.0 + pan) * velocity * track.gain
            for s in 0..<sample.count {
                let idx = writeStart + s
                if idx >= left.count { break }
                left[idx] += sample.data[s] * leftGain
                right[idx] += sample.data[s] * rightGain
            }
        }

        guard let stemA = track.stemA, let stemB = track.stemB else {
            write(plain, pan: track.pan)
            return
        }
        if stepIdx < stemA.count && stemA[stepIdx] {
            write(plain, pan: -track.panSpread)
        }
        if stepIdx < stemB.count && stemB[stepIdx] {
            write(lookup(drifted: true) ?? plain, pan: track.panSpread)
        }
    }

    /// Render each selected track as a separate stereo buffer.
    static func renderStems(
        pattern: SequencerPattern,
        sampleCache: SampleCache,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int,
        setups: [GDSPTrackSetup] = [],
        lfoConfigs: [LFOPersistedConfig] = []
    ) -> [StereoBuffer] {
        trackIndices.map { idx in
            var buffer = render(
                pattern: pattern,
                sampleCache: sampleCache,
                trackIndices: [idx],
                steps: steps,
                repetitions: repetitions,
                setups: setups,
                lfoConfigs: lfoConfigs
            )
            buffer.name = pattern.tracks[idx].name
            return buffer
        }
    }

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

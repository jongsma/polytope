# Export System -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Export patterns as WAV, AIFF, or MIDI with per-track selection, configurable length, and stem/mix modes.

**Architecture:** Three independent modules: `AudioExporter` renders selected tracks to stereo buffers and writes WAV/AIFF, `MIDIExporter` generates note events and writes SMF, `ExportView` is the SwiftUI dialog that drives both. An EXPORT button in TransportBar opens the sheet.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation (for audio file writing), Foundation (for MIDI binary format)

---

## File Structure

```
Sources/GroovyBox/
  Export/
    AudioExporter.swift           # Offline audio render + WAV/AIFF file writing
    MIDIExporter.swift            # MIDI event generation + SMF file writing
    ExportView.swift              # Export dialog sheet UI
  Views/
    TransportBar.swift            # Add EXPORT button
  ContentView.swift               # Present export sheet
Tests/GroovyBoxTests/
    AudioExporterTests.swift      # Audio render tests
    MIDIExporterTests.swift       # MIDI generation tests
```

---

### Task 1: AudioExporter -- Offline Render Engine

**Files:**
- Create: `Sources/GroovyBox/Export/AudioExporter.swift`
- Create: `Tests/GroovyBoxTests/AudioExporterTests.swift`

- [ ] **Step 1: Write failing tests**

Create `Tests/GroovyBoxTests/AudioExporterTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Audio Exporter Tests")
struct AudioExporterTests {

    @Test("Render produces correct sample count for 16 steps at 120 BPM")
    func renderLength() {
        let pattern = SequencerPattern()
        let cache = makeSampleCache(pattern: pattern)
        let result = AudioExporter.render(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0],
            steps: 16,
            repetitions: 1
        )
        let samplesPerStep = Int(round(Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0))
        let expected = samplesPerStep * 16
        #expect(result.left.count == expected)
        #expect(result.right.count == expected)
    }

    @Test("Render with repetitions multiplies length")
    func renderRepetitions() {
        let pattern = SequencerPattern()
        let cache = makeSampleCache(pattern: pattern)
        let result1 = AudioExporter.render(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0],
            steps: 16,
            repetitions: 1
        )
        let result2 = AudioExporter.render(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0],
            steps: 16,
            repetitions: 2
        )
        #expect(result2.left.count == result1.left.count * 2)
    }

    @Test("Render with active step produces non-silent output")
    func renderWithStep() {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true
        let cache = makeSampleCache(pattern: pattern)
        let result = AudioExporter.render(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0],
            steps: 16,
            repetitions: 1
        )
        let peak = result.left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.001, "Active step should produce audio")
    }

    @Test("Stems mode produces separate buffers per track")
    func renderStems() {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[1].steps[4] = true
        let cache = makeSampleCache(pattern: pattern)
        let stems = AudioExporter.renderStems(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0, 1],
            steps: 16,
            repetitions: 1
        )
        #expect(stems.count == 2)
        #expect(stems[0].name == "kick")
        #expect(stems[1].name == "snare")
    }

    private func makeSampleCache(pattern: SequencerPattern) -> SampleCache {
        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        return cache
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter AudioExporterTests 2>&1 | head -20`
Expected: Compilation error -- `AudioExporter` not defined.

- [ ] **Step 3: Implement AudioExporter**

Create `Sources/GroovyBox/Export/AudioExporter.swift`:

```swift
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

enum AudioExporter {
    /// Render selected tracks mixed into one stereo buffer.
    static func render(
        pattern: SequencerPattern,
        sampleCache: SampleCache,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int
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
                    let stepIdx = step % track.steps.count
                    if !track.steps[stepIdx] { continue }

                    // Get sample
                    let sample: [Float]?
                    if track.name == "bass" {
                        let noteIdx = step % pattern.bassNotes.count
                        let note = pattern.bassNotes[noteIdx]
                        sample = sampleCache.bassHitSample(for: note)
                    } else {
                        sample = sampleCache.hitSample(for: track.name)
                    }
                    guard let hitSample = sample else { continue }

                    let velocity = track.velocities[stepIdx]
                    let gain = track.gain

                    // Determine pan
                    let pan: Float
                    if let stemA = track.stemA, let stemB = track.stemB {
                        let aOn = stepIdx < stemA.count && stemA[stepIdx]
                        let bOn = stepIdx < stemB.count && stemB[stepIdx]
                        if aOn && bOn { pan = 0 }
                        else if aOn { pan = -track.panSpread }
                        else if bOn { pan = track.panSpread }
                        else { pan = 0 }
                    } else {
                        pan = 0
                    }

                    let leftGain = min(1.0, 1.0 - pan) * velocity * gain
                    let rightGain = min(1.0, 1.0 + pan) * velocity * gain

                    let writeStart = max(0, stepOffset + grooveOffset)
                    for s in 0..<hitSample.count {
                        let idx = writeStart + s
                        if idx >= totalSamples { break }
                        left[idx] += hitSample[s] * leftGain
                        right[idx] += hitSample[s] * rightGain
                    }
                }
            }
        }

        // Soft clip
        for i in 0..<totalSamples {
            left[i] = tanh(left[i]) * 0.98
            right[i] = tanh(right[i]) * 0.98
        }

        return StereoBuffer(left: left, right: right, name: "mix")
    }

    /// Render each selected track as a separate stereo buffer.
    static func renderStems(
        pattern: SequencerPattern,
        sampleCache: SampleCache,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int
    ) -> [StereoBuffer] {
        trackIndices.map { idx in
            var buffer = render(
                pattern: pattern,
                sampleCache: sampleCache,
                trackIndices: [idx],
                steps: steps,
                repetitions: repetitions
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
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter AudioExporterTests 2>&1 | tail -15`
Expected: All 4 audio exporter tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Export/AudioExporter.swift \
      Tests/GroovyBoxTests/AudioExporterTests.swift
git commit -m "feat: add AudioExporter for offline WAV/AIFF rendering"
```

---

### Task 2: MIDIExporter -- MIDI File Writer

**Files:**
- Create: `Sources/GroovyBox/Export/MIDIExporter.swift`
- Create: `Tests/GroovyBoxTests/MIDIExporterTests.swift`

- [ ] **Step 1: Write failing tests**

Create `Tests/GroovyBoxTests/MIDIExporterTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("MIDI Exporter Tests")
struct MIDIExporterTests {

    @Test("MIDI note mapping for percussion tracks")
    func percussionMapping() {
        #expect(MIDIExporter.midiNote(for: "kick", noteHz: nil) == 36)
        #expect(MIDIExporter.midiNote(for: "snare", noteHz: nil) == 38)
        #expect(MIDIExporter.midiNote(for: "hihat", noteHz: nil) == 42)
        #expect(MIDIExporter.midiNote(for: "openhat", noteHz: nil) == 46)
        #expect(MIDIExporter.midiNote(for: "clap", noteHz: nil) == 39)
    }

    @Test("MIDI note mapping for tonal tracks")
    func tonalMapping() {
        // C2 = 65.41 Hz -> MIDI note 36
        #expect(MIDIExporter.midiNote(for: "bass", noteHz: 65.41) == 36)
        // A2 = 110 Hz -> MIDI note 45
        #expect(MIDIExporter.midiNote(for: "bass", noteHz: 110.0) == 45)
        // C3 = 130.81 Hz -> MIDI note 48
        #expect(MIDIExporter.midiNote(for: "bass", noteHz: 130.81) == 48)
    }

    @Test("Generate events produces correct count")
    func eventCount() {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].steps[4] = true
        let events = MIDIExporter.generateEvents(
            pattern: pattern,
            trackIndex: 0,
            steps: 16,
            repetitions: 1
        )
        // 2 active steps = 2 note-on + 2 note-off = 4 events
        #expect(events.count == 4)
    }

    @Test("MIDI file data is non-empty")
    func midiFileData() {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true
        let data = MIDIExporter.exportMix(
            pattern: pattern,
            trackIndices: [0],
            steps: 16,
            repetitions: 1
        )
        #expect(data.count > 14, "MIDI file should have header + track data")
        // Check MThd header
        let header = String(data: data.prefix(4), encoding: .ascii)
        #expect(header == "MThd")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter MIDIExporterTests 2>&1 | head -20`
Expected: Compilation error.

- [ ] **Step 3: Implement MIDIExporter**

Create `Sources/GroovyBox/Export/MIDIExporter.swift`:

```swift
import Foundation

struct MIDIEvent: Comparable {
    var tick: Int
    var status: UInt8
    var data1: UInt8
    var data2: UInt8

    static func < (lhs: MIDIEvent, rhs: MIDIEvent) -> Bool {
        lhs.tick < rhs.tick
    }
}

enum MIDIExporter {
    static let ticksPerQuarter: Int = 480

    /// GM drum map
    static let drumMap: [String: UInt8] = [
        "kick": 36, "snare": 38, "hihat": 42,
        "openhat": 46, "clap": 39, "bass": 36
    ]

    /// Convert frequency to MIDI note number
    static func midiNote(for trackName: String, noteHz: Double?) -> UInt8 {
        if let hz = noteHz, hz > 0 {
            // MIDI note = 69 + 12 * log2(freq / 440)
            let note = 69 + 12 * log2(hz / 440.0)
            return UInt8(max(0, min(127, Int(round(note)))))
        }
        return drumMap[trackName] ?? 60
    }

    /// Generate MIDI events for a single track
    static func generateEvents(
        pattern: SequencerPattern,
        trackIndex: Int,
        steps: Int,
        repetitions: Int
    ) -> [MIDIEvent] {
        let track = pattern.tracks[trackIndex]
        let ticksPerStep = ticksPerQuarter / 4  // 16th notes
        var events: [MIDIEvent] = []

        for rep in 0..<repetitions {
            let repOffset = rep * steps * ticksPerStep
            for step in 0..<steps {
                let stepIdx = step % track.steps.count
                if !track.steps[stepIdx] { continue }

                let tick = repOffset + step * ticksPerStep
                let velocity = UInt8(max(1, min(127, Int(track.velocities[stepIdx] * 127))))

                // Determine MIDI note
                let noteHz: Double?
                if track.name == "bass" {
                    let noteIdx = step % pattern.bassNotes.count
                    noteHz = Const.bassNotes[pattern.bassNotes[noteIdx]]
                } else {
                    noteHz = nil
                }
                let note = midiNote(for: track.name, noteHz: noteHz)

                // Channel: 10 (0x09) for percussion, 1 (0x00) for tonal
                let channel: UInt8 = (track.name != "bass") ? 0x09 : 0x00

                // Note on
                events.append(MIDIEvent(tick: tick, status: 0x90 | channel, data1: note, data2: velocity))
                // Note off (just before next step)
                events.append(MIDIEvent(tick: tick + ticksPerStep - 1, status: 0x80 | channel, data1: note, data2: 0))
            }
        }

        return events.sorted()
    }

    /// Export as Type 0 (all tracks in one MIDI track)
    static func exportMix(
        pattern: SequencerPattern,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int
    ) -> Data {
        var allEvents: [MIDIEvent] = []
        for idx in trackIndices {
            allEvents.append(contentsOf: generateEvents(pattern: pattern, trackIndex: idx, steps: steps, repetitions: repetitions))
        }
        allEvents.sort()

        // Add tempo event at tick 0
        let tempoMicros = Int(60_000_000 / pattern.bpm)

        var trackData = Data()
        // Tempo meta event
        trackData.append(contentsOf: variableLength(0)) // delta = 0
        trackData.append(contentsOf: [0xFF, 0x51, 0x03])
        trackData.append(UInt8((tempoMicros >> 16) & 0xFF))
        trackData.append(UInt8((tempoMicros >> 8) & 0xFF))
        trackData.append(UInt8(tempoMicros & 0xFF))

        // MIDI events
        var lastTick = 0
        for event in allEvents {
            let delta = event.tick - lastTick
            trackData.append(contentsOf: variableLength(delta))
            trackData.append(event.status)
            trackData.append(event.data1)
            trackData.append(event.data2)
            lastTick = event.tick
        }

        // End of track
        trackData.append(contentsOf: variableLength(0))
        trackData.append(contentsOf: [0xFF, 0x2F, 0x00])

        return buildSMF(format: 0, tracks: [trackData])
    }

    /// Export as Type 1 (one MIDI track per selected track)
    static func exportStems(
        pattern: SequencerPattern,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int
    ) -> Data {
        let tempoMicros = Int(60_000_000 / pattern.bpm)

        // Tempo track
        var tempoTrack = Data()
        tempoTrack.append(contentsOf: variableLength(0))
        tempoTrack.append(contentsOf: [0xFF, 0x51, 0x03])
        tempoTrack.append(UInt8((tempoMicros >> 16) & 0xFF))
        tempoTrack.append(UInt8((tempoMicros >> 8) & 0xFF))
        tempoTrack.append(UInt8(tempoMicros & 0xFF))
        tempoTrack.append(contentsOf: variableLength(0))
        tempoTrack.append(contentsOf: [0xFF, 0x2F, 0x00])

        var tracks = [tempoTrack]

        for idx in trackIndices {
            let events = generateEvents(pattern: pattern, trackIndex: idx, steps: steps, repetitions: repetitions)
            var trackData = Data()

            // Track name meta event
            let name = pattern.tracks[idx].label.data(using: .ascii) ?? Data()
            trackData.append(contentsOf: variableLength(0))
            trackData.append(contentsOf: [0xFF, 0x03])
            trackData.append(contentsOf: variableLength(name.count))
            trackData.append(name)

            var lastTick = 0
            for event in events {
                let delta = event.tick - lastTick
                trackData.append(contentsOf: variableLength(delta))
                trackData.append(event.status)
                trackData.append(event.data1)
                trackData.append(event.data2)
                lastTick = event.tick
            }

            trackData.append(contentsOf: variableLength(0))
            trackData.append(contentsOf: [0xFF, 0x2F, 0x00])
            tracks.append(trackData)
        }

        return buildSMF(format: 1, tracks: tracks)
    }

    /// Build Standard MIDI File from track data
    private static func buildSMF(format: UInt16, tracks: [Data]) -> Data {
        var smf = Data()

        // MThd header
        smf.append(contentsOf: [0x4D, 0x54, 0x68, 0x64]) // "MThd"
        smf.append(contentsOf: uint32BE(6)) // header length
        smf.append(contentsOf: uint16BE(format))
        smf.append(contentsOf: uint16BE(UInt16(tracks.count)))
        smf.append(contentsOf: uint16BE(UInt16(ticksPerQuarter)))

        // MTrk chunks
        for track in tracks {
            smf.append(contentsOf: [0x4D, 0x54, 0x72, 0x6B]) // "MTrk"
            smf.append(contentsOf: uint32BE(UInt32(track.count)))
            smf.append(track)
        }

        return smf
    }

    private static func variableLength(_ value: Int) -> [UInt8] {
        var v = value
        var bytes: [UInt8] = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 {
            bytes.insert(UInt8(v & 0x7F) | 0x80, at: 0)
            v >>= 7
        }
        return bytes
    }

    private static func uint16BE(_ v: UInt16) -> [UInt8] {
        [UInt8(v >> 8), UInt8(v & 0xFF)]
    }

    private static func uint32BE(_ v: UInt32) -> [UInt8] {
        [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter MIDIExporterTests 2>&1 | tail -15`
Expected: All 4 MIDI tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Export/MIDIExporter.swift \
      Tests/GroovyBoxTests/MIDIExporterTests.swift
git commit -m "feat: add MIDIExporter for Standard MIDI File export"
```

---

### Task 3: ExportView + TransportBar Integration

**Files:**
- Create: `Sources/GroovyBox/Export/ExportView.swift`
- Modify: `Sources/GroovyBox/Views/TransportBar.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Create ExportView**

Create `Sources/GroovyBox/Export/ExportView.swift`:

```swift
import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    let patternView: PatternView
    let sampleCache: SampleCache?
    @Binding var isPresented: Bool

    @State private var selectedTracks: Set<Int> = Set(0..<Const.tracks.count)
    @State private var format: String = "WAV 16-bit"
    @State private var steps: Int = 16
    @State private var repetitions: Int = 1
    @State private var exportMode: String = "Mix"
    @State private var bypassFX: Bool = false

    private let formats = ["WAV 16-bit", "WAV 24-bit", "AIFF 16-bit", "AIFF 24-bit", "MIDI"]
    private let modes = ["Mix", "Stems"]

    var body: some View {
        VStack(spacing: 16) {
            Text("EXPORT")
                .font(GroovyTheme.mono(18, weight: .bold))
                .foregroundStyle(GroovyTheme.accent)

            // Track selection
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("TRACKS")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                    Spacer()
                    Button {
                        if selectedTracks.count == Const.tracks.count {
                            selectedTracks.removeAll()
                        } else {
                            selectedTracks = Set(0..<Const.tracks.count)
                        }
                    } label: {
                        Text(selectedTracks.count == Const.tracks.count ? "NONE" : "ALL")
                            .font(GroovyTheme.mono(11, weight: .bold))
                            .foregroundStyle(GroovyTheme.overlay1)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    ForEach(Array(Const.tracks.enumerated()), id: \.offset) { idx, track in
                        let isSelected = selectedTracks.contains(idx)
                        let color = GroovyTheme.trackColor(track)
                        Button {
                            if isSelected { selectedTracks.remove(idx) }
                            else { selectedTracks.insert(idx) }
                        } label: {
                            Text(patternView.displayName(for: track))
                                .font(GroovyTheme.mono(11, weight: .bold))
                                .foregroundStyle(isSelected ? GroovyTheme.base : color)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(isSelected ? color : GroovyTheme.surface0)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Settings row
            HStack(spacing: 20) {
                // Format
                VStack(alignment: .leading, spacing: 4) {
                    Text("FORMAT")
                        .font(GroovyTheme.mono(10, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                    Picker("", selection: $format) {
                        ForEach(formats, id: \.self) { Text($0) }
                    }
                    .frame(width: 120)
                }

                // Steps
                VStack(alignment: .leading, spacing: 4) {
                    Text("STEPS")
                        .font(GroovyTheme.mono(10, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                    Picker("", selection: $steps) {
                        Text("16").tag(16)
                        Text("32").tag(32)
                        Text("64").tag(64)
                    }
                    .frame(width: 70)
                }

                // Repetitions
                VStack(alignment: .leading, spacing: 4) {
                    Text("REPEAT")
                        .font(GroovyTheme.mono(10, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                    Picker("", selection: $repetitions) {
                        ForEach(1...16, id: \.self) { Text("\($0)x").tag($0) }
                    }
                    .frame(width: 70)
                }

                // Export mode
                VStack(alignment: .leading, spacing: 4) {
                    Text("MODE")
                        .font(GroovyTheme.mono(10, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                    Picker("", selection: $exportMode) {
                        ForEach(modes, id: \.self) { Text($0) }
                    }
                    .frame(width: 80)
                }

                // Bypass FX
                if format != "MIDI" {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("BYPASS FX")
                            .font(GroovyTheme.mono(10, weight: .bold))
                            .foregroundStyle(GroovyTheme.overlay1)
                        Toggle("", isOn: $bypassFX)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }

            // Buttons
            HStack(spacing: 16) {
                Button("Cancel") {
                    isPresented = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(GroovyTheme.overlay1)

                Button("Export") {
                    performExport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedTracks.isEmpty)
            }
        }
        .padding(24)
        .background(GroovyTheme.mantle)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .frame(width: 700)
    }

    private func performExport() {
        let indices = Array(selectedTracks).sorted()

        if format == "MIDI" {
            exportMIDI(indices: indices)
        } else {
            exportAudio(indices: indices)
        }
    }

    private func exportAudio(indices: [Int]) {
        guard let cache = sampleCache else { return }

        let audioFormat: AudioExportFormat
        switch format {
        case "WAV 24-bit": audioFormat = .wav24
        case "AIFF 16-bit": audioFormat = .aiff16
        case "AIFF 24-bit": audioFormat = .aiff24
        default: audioFormat = .wav16
        }

        if exportMode == "Stems" {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.title = "Choose Export Folder"
            guard panel.runModal() == .OK, let folder = panel.url else { return }

            let stems = AudioExporter.renderStems(
                pattern: patternView.pending,
                sampleCache: cache,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions
            )
            for stem in stems {
                let url = folder.appendingPathComponent("\(stem.name).\(audioFormat.fileExtension)")
                try? AudioExporter.write(buffer: stem, to: url, format: audioFormat)
            }
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: audioFormat.fileExtension)!]
            panel.nameFieldStringValue = "export.\(audioFormat.fileExtension)"
            panel.title = "Export Audio"
            guard panel.runModal() == .OK, let url = panel.url else { return }

            let buffer = AudioExporter.render(
                pattern: patternView.pending,
                sampleCache: cache,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions
            )
            try? AudioExporter.write(buffer: buffer, to: url, format: audioFormat)
        }

        isPresented = false
    }

    private func exportMIDI(indices: [Int]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mid")!]
        panel.nameFieldStringValue = "export.mid"
        panel.title = "Export MIDI"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let data: Data
        if exportMode == "Stems" {
            data = MIDIExporter.exportStems(
                pattern: patternView.pending,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions
            )
        } else {
            data = MIDIExporter.exportMix(
                pattern: patternView.pending,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions
            )
        }

        try? data.write(to: url)
        isPresented = false
    }
}
```

- [ ] **Step 2: Add EXPORT button to TransportBar**

In `Sources/GroovyBox/Views/TransportBar.swift`, add a new property after `var onOpen`:

```swift
    var onExport: (() -> Void)?
```

Add the EXPORT button after the OPEN button (in the SAVE/OPEN HStack):

```swift
                Button {
                    onExport?()
                } label: {
                    Text("EXPORT")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(GroovyTheme.mantle)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Export pattern")
```

- [ ] **Step 3: Wire export in ContentView**

In `Sources/GroovyBox/ContentView.swift`, add state:

```swift
    @State private var showExport = false
```

Update TransportBar call to add onExport:

```swift
                        onExport: { showExport = true }
```

Add the export sheet after the editor panel in the VStack, using `.sheet`:

```swift
                .sheet(isPresented: $showExport) {
                    ExportView(
                        patternView: engine.patternView,
                        sampleCache: engine.sampleCache,
                        isPresented: $showExport
                    )
                }
```

Also expose `sampleCache` on `SequencerEngine` as a read-only property. In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, the `sampleCache` is already a property but it's private. Change:

```swift
    private var sampleCache: SampleCache?
```

to:

```swift
    private(set) var sampleCache: SampleCache?
```

- [ ] **Step 4: Build and test**

Run: `swift build 2>&1 | tail -5`
Expected: Build succeeds.

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Export/ExportView.swift \
      Sources/GroovyBox/Views/TransportBar.swift \
      Sources/GroovyBox/ContentView.swift \
      Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "feat: add ExportView dialog with EXPORT button in transport bar"
```

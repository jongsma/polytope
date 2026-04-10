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

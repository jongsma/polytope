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

    /// Generate MIDI events for a single track: one continuous run of
    /// `steps * repetitions` steps on the master clock, the track playing
    /// its own step (`SequencerPattern.trackStep`) as the callback does.
    /// A run shorter than the master length cuts longer tracks to `steps`
    /// (plan review 9).
    static func generateEvents(
        pattern source: SequencerPattern,
        trackIndex: Int,
        steps: Int,
        repetitions: Int
    ) -> [MIDIEvent] {
        let pattern = steps < source.masterLength ? source.clampingLengths(to: steps) : source
        let track = pattern.tracks[trackIndex]
        var events: [MIDIEvent] = []
        appendEvents(&events, rhythm: TrackRhythm(track), kit: track,
                     masterLength: max(1, pattern.masterLength),
                     steps: max(0, steps) * max(0, repetitions), startStep: 0)
        return events.sorted()
    }

    /// The song's events for one track (S13): each row in order plays its
    /// pattern's rhythm (`rhythm(at:)`, the kit from `tracks`) for
    /// `repeats x masterLength` steps on the row-local clock, as the
    /// callback plays it (the master step and every track's step count
    /// from the row start and run on across the row's passes), from the
    /// row's start step (`SongTiming.rowStartSteps`). A track muted in a
    /// row has no events there. Mixer mute and solo are not applied, as in
    /// the pattern export.
    static func generateSongEvents(pattern: SequencerPattern, trackIndex: Int) -> [MIDIEvent] {
        guard pattern.tracks.indices.contains(trackIndex) else { return [] }
        let kit = pattern.tracks[trackIndex]
        let masterLength = { pattern.songMasterLength(ofPattern: $0) }
        var events: [MIDIEvent] = []
        var start = 0
        for row in pattern.song.rows {
            let steps = SongTiming.rowSteps(row, masterLength: masterLength)
            defer { start += steps }
            if row.muteMask & (1 << trackIndex) != 0 { continue }
            let rhythm = pattern.rhythm(at: row.pattern)
            guard rhythm.tracks.indices.contains(trackIndex) else { continue }
            appendEvents(&events, rhythm: rhythm.tracks[trackIndex], kit: kit,
                         masterLength: max(1, masterLength(row.pattern)), steps: steps, startStep: start)
        }
        return events.sorted()
    }

    /// Note on / off pairs for `steps` steps of `rhythm` on its own clock
    /// (step `e` from 0: master step `e % masterLength`, the track's step
    /// from `SequencerPattern.trackStep`), placed from `startStep` on.
    private static func appendEvents(_ events: inout [MIDIEvent], rhythm: TrackRhythm, kit: TrackState,
                                     masterLength: Int, steps: Int, startStep: Int) {
        let ticksPerStep = ticksPerQuarter / 4  // 16th notes
        for e in 0..<max(0, steps) {
            let master = e % masterLength
            let stepIdx = SequencerPattern.trackStep(length: rhythm.length, resetAtMaster: rhythm.resetAtMaster,
                                                     masterStep: master, stepsElapsed: e)
            guard stepIdx >= 0, stepIdx < rhythm.steps.count, rhythm.steps[stepIdx] else { continue }

            let tick = (startStep + e) * ticksPerStep
            let velocity = UInt8(Velocity.units(rhythm.velocities[stepIdx]))

            // Determine MIDI note
            let noteHz: Double?
            if kit.engine.isTonal, stepIdx < rhythm.notes.count {
                noteHz = Const.bassNotes[rhythm.notes[stepIdx]]
            } else {
                noteHz = nil
            }
            let note = midiNote(for: kit.name, noteHz: noteHz)

            // Channel: 10 (0x09) for percussion, 1 (0x00) for tonal
            let channel: UInt8 = kit.engine.isTonal ? 0x00 : 0x09

            // Note on
            events.append(MIDIEvent(tick: tick, status: 0x90 | channel, data1: note, data2: velocity))
            // Note off (just before next step)
            events.append(MIDIEvent(tick: tick + ticksPerStep - 1, status: 0x80 | channel, data1: note, data2: 0))
        }
    }

    /// The events `source` exports for one track: the pattern's
    /// (`steps`, `repetitions`) or the song's.
    static func events(pattern: SequencerPattern, trackIndex: Int, steps: Int, repetitions: Int,
                       source: ExportSource) -> [MIDIEvent] {
        switch source {
        case .pattern:
            return generateEvents(pattern: pattern, trackIndex: trackIndex, steps: steps,
                                  repetitions: repetitions)
        case .song:
            return generateSongEvents(pattern: pattern, trackIndex: trackIndex)
        }
    }

    /// Export as Type 0 (all tracks in one MIDI track); `steps` and
    /// `repetitions` are not read for a song.
    static func exportMix(
        pattern: SequencerPattern,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int,
        source: ExportSource = .pattern
    ) -> Data {
        var allEvents: [MIDIEvent] = []
        for idx in trackIndices {
            allEvents.append(contentsOf: events(pattern: pattern, trackIndex: idx, steps: steps,
                                               repetitions: repetitions, source: source))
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

    /// Export as Type 1 (one MIDI track per selected track); `steps` and
    /// `repetitions` are not read for a song.
    static func exportStems(
        pattern: SequencerPattern,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int,
        source: ExportSource = .pattern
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
            let trackEvents = Self.events(pattern: pattern, trackIndex: idx, steps: steps,
                                          repetitions: repetitions, source: source)
            var trackData = Data()

            // Track name meta event
            let name = pattern.tracks[idx].label.data(using: .ascii) ?? Data()
            trackData.append(contentsOf: variableLength(0))
            trackData.append(contentsOf: [0xFF, 0x03])
            trackData.append(contentsOf: variableLength(name.count))
            trackData.append(name)

            var lastTick = 0
            for event in trackEvents {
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

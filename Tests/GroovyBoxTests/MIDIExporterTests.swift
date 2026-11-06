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

    @Test("Velocity exports as rounded units: n / 127 -> n, 0.5 -> 64")
    func velocityRounds() {
        for (stored, expected) in [(Float(64) / 127, UInt8(64)), (0.5, 64), (1.0, 127)] {
            var pattern = SequencerPattern()
            pattern.tracks[0].steps[0] = true
            pattern.tracks[0].velocities[0] = stored
            let events = MIDIExporter.generateEvents(pattern: pattern, trackIndex: 0,
                                                     steps: 16, repetitions: 1)
            let noteOn = events.first { $0.status & 0xF0 == 0x90 }
            #expect(noteOn?.data2 == expected, "stored \(stored)")
        }
    }
}

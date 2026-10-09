import Testing
import Foundation
@testable import GroovyBox

@Suite("Preset Tests")
struct PresetTests {

    @Test("RhythmModeCodable round-trips manual")
    func codableManual() throws {
        let original = RhythmModeCodable(from: .manual)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        #expect(decoded.toRhythmMode() == .manual)
    }

    @Test("RhythmModeCodable round-trips euclidean")
    func codableEuclidean() throws {
        let original = RhythmModeCodable(from: .euclidean(EuclideanGenerator(k: 3, n: 8)))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        #expect(decoded.toRhythmMode() == .euclidean(EuclideanGenerator(k: 3, n: 8)))
    }

    @Test("RhythmModeCodable round-trips aksak")
    func codableAksak() throws {
        let original = RhythmModeCodable(from: .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 16)))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        if case .aksak(let gen) = decoded.toRhythmMode() {
            #expect(gen.groups == [3, 2, 2])
        } else {
            Issue.record("Expected aksak")
        }
    }

    @Test("RhythmModeCodable round-trips polyrhythm")
    func codablePolyrhythm() throws {
        let original = RhythmModeCodable(from: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        if case .polyrhythm(let gen) = decoded.toRhythmMode() {
            #expect(gen.k1 == 3)
            #expect(gen.n1 == 8)
            #expect(gen.k2 == 4)
            #expect(gen.n2 == 8)
        } else {
            Issue.record("Expected polyrhythm")
        }
    }

    @Test("RhythmModeCodable round-trips phase")
    func codablePhase() throws {
        let source: [Bool] = [true, false, true, false]
        let original = RhythmModeCodable(from: .phase(PhaseGenerator(source: source, offset: 2)))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        if case .phase(let gen) = decoded.toRhythmMode() {
            #expect(gen.source == source)
            #expect(gen.offset == 2)
        } else {
            Issue.record("Expected phase")
        }
    }

    @Test("RhythmModeCodable round-trips fibonacci")
    func codableFibonacci() throws {
        let mode = RhythmMode.fibonacci(FibonacciGenerator(begin: 89, end: 610, wrap: true, totalSteps: 32))
        let original = RhythmModeCodable(from: mode)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        #expect(decoded.toRhythmMode() == mode)
    }

    @Test("Legacy fibonacci preset without range loads the default range")
    func legacyFibonacciLoads() throws {
        let json = #"{"type":"fibonacci"}"#
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: Data(json.utf8))
        guard case .fibonacci(let gen) = decoded.toRhythmMode() else {
            Issue.record("Expected fibonacci mode"); return
        }
        #expect(gen.begin == 0)
        #expect(gen.end == 55)
        #expect(gen.wrap == false)
    }

    @Test("GroovyPreset round-trips full session")
    func presetRoundTrip() throws {
        let preset = GroovyPreset(
            bpm: 135.0,
            groove: "Shuffle",
            stepCount: 16,
            bassNotes: [String](repeating: "D2", count: 16),
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: [true, false, false, false, true, false, false, false,
                            true, false, false, false, true, false, false, false],
                    velocities: [Float](repeating: 1.0, count: 16),
                    gain: 0.8,
                    muted: false,
                    patternOffset: 2,
                    panSpread: 0.6,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .euclidean(EuclideanGenerator(k: 4, n: 16))),
                    synthParams: ["decay": 0.5, "pitch": 60.0],
                    engineName: "PitchSweepDrum",
                    displayName: nil
                )
            ]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(preset)
        let decoded = try JSONDecoder().decode(GroovyPreset.self, from: data)

        #expect(decoded.bpm == 135.0)
        #expect(decoded.groove == "Shuffle")
        #expect(decoded.tracks.count == 1)
        #expect(decoded.tracks[0].name == "kick")
        #expect(decoded.tracks[0].patternOffset == 2)
        #expect(decoded.tracks[0].gain == 0.8)
    }

    @Test("Full preset with all rhythm modes encodes and decodes")
    func allModesRoundTrip() throws {
        let modes: [(String, RhythmMode)] = [
            ("manual", .manual),
            ("euclidean", .euclidean(EuclideanGenerator(k: 5, n: 16))),
            ("aksak", .aksak(AksakGenerator(groups: [2, 3, 2], totalSteps: 16))),
            ("polyrhythm", .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 5, n2: 8))),
            ("phase", .phase(PhaseGenerator(source: [true, false, true, false], offset: 1))),
            ("golomb", .golomb(GolombGenerator(order: 6, totalSteps: 16))),
            ("drunk", .drunk(DrunkGenerator(density: 0.7, totalSteps: 16))),
            ("fibonacci", .fibonacci(FibonacciGenerator(begin: 5, end: 144, totalSteps: 16))),
            ("cellular", .cellular(CellularGenerator(rule: 110, totalSteps: 16))),
        ]

        for (name, mode) in modes {
            let codable = RhythmModeCodable(from: mode)
            let data = try JSONEncoder().encode(codable)
            let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
            let restored = decoded.toRhythmMode()
            #expect(restored == mode, "Round-trip failed for \(name)")
        }
    }

    @Test("Preset with old clap params loads without crash")
    func oldClapParamsLoad() throws {
        let json = """
        {
            "version": 1,
            "bpm": 120,
            "groove": "Straight",
            "stepCount": 16,
            "bassNotes": ["C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2"],
            "tracks": [{
                "name": "clap",
                "steps": [false,false,false,false,true,false,false,false,false,false,false,false,true,false,false,false],
                "velocities": [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
                "gain": 1.0,
                "muted": false,
                "patternOffset": 0,
                "panSpread": 0.6,
                "timbreDrift": 0.15,
                "rhythmMode": {"type": "manual"},
                "synthParams": {"n_layers": 5, "spread_ms": 12, "layer_decay": 0.009, "body_decay": 0.09}
            }]
        }
        """
        let data = json.data(using: .utf8)!
        let preset = try GroovyPreset.decode(from: data)
        #expect(preset.tracks[0].name == "clap")
        #expect(preset.tracks[0].synthParams["n_layers"] == 5)
    }

    @Test("GroovyPreset JSON is human-readable")
    func presetIsReadable() throws {
        let preset = GroovyPreset(
            bpm: 120.0,
            groove: "Straight",
            stepCount: 16,
            bassNotes: [String](repeating: "C2", count: 16),
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: [true, false, false, false],
                    velocities: [1.0, 1.0, 1.0, 1.0],
                    gain: 1.0,
                    muted: false,
                    patternOffset: 0,
                    panSpread: 0.6,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .manual),
                    synthParams: [:],
                    engineName: "PitchSweepDrum",
                    displayName: nil
                )
            ]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(preset)
        let json = String(data: data, encoding: .utf8)!
        #expect(json.contains("\"bpm\""))
        #expect(json.contains("\"kick\""))
        #expect(json.contains("\"version\""))
    }

    @Test("TrackPreset round-trips per-track pan")
    func presetPanRoundTrip() throws {
        let preset = GroovyPreset(
            bpm: 120,
            groove: "Straight",
            stepCount: 16,
            bassNotes: nil,
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: [Bool](repeating: false, count: 16),
                    velocities: [Float](repeating: 1.0, count: 16),
                    gain: 1.0,
                    muted: false,
                    patternOffset: 0,
                    panSpread: 0.6,
                    pan: -0.4,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .manual),
                    synthParams: [:],
                    engineName: "PitchSweepDrum"
                )
            ]
        )
        let data = try preset.encode()
        let decoded = try GroovyPreset.decode(from: data)
        #expect(decoded.tracks[0].pan == -0.4)
    }

    @Test("Legacy presets without pan decode with pan = 0")
    func legacyPresetPanDefaults() throws {
        let json = """
        {
            "version": 1,
            "bpm": 120,
            "groove": "Straight",
            "stepCount": 16,
            "tracks": [{
                "name": "kick",
                "steps": [false,false,false,false,false,false,false,false,false,false,false,false,false,false,false,false],
                "velocities": [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
                "gain": 1.0,
                "muted": false,
                "patternOffset": 0,
                "panSpread": 0.6,
                "timbreDrift": 0.15,
                "rhythmMode": {"type": "manual"},
                "synthParams": {}
            }]
        }
        """
        let data = json.data(using: .utf8)!
        let preset = try GroovyPreset.decode(from: data)
        #expect(preset.tracks[0].pan == 0)
    }

    @Test("PatternView pan getter / setter round-trip and clamp")
    @MainActor
    func patternViewPanRoundTrip() async throws {
        let pv = PatternView()
        #expect(pv.pan(for: "kick") == 0)
        pv.setPan(track: "kick", pan: -0.5)
        #expect(pv.pan(for: "kick") == -0.5)
        pv.setPan(track: "kick", pan: 2.0)   // clamps to +1
        #expect(pv.pan(for: "kick") == 1.0)
        pv.setPan(track: "kick", pan: -2.0)  // clamps to -1
        #expect(pv.pan(for: "kick") == -1.0)
    }

    @Test("TrackPreset includes engineName and displayName")
    func presetEngineAndName() throws {
        let preset = GroovyPreset(
            bpm: 120,
            groove: "Straight",
            stepCount: 16,
            bassNotes: [String](repeating: "C2", count: 16),
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: [Bool](repeating: false, count: 16),
                    velocities: [Float](repeating: 1.0, count: 16),
                    gain: 1.0,
                    muted: false,
                    patternOffset: 0,
                    panSpread: 0.6,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .manual),
                    synthParams: [:],
                    engineName: "DualOscNoise",
                    displayName: "TOM"
                )
            ]
        )

        let data = try preset.encode()
        let decoded = try GroovyPreset.decode(from: data)
        #expect(decoded.tracks[0].engineName == "DualOscNoise")
        #expect(decoded.tracks[0].displayName == "TOM")
    }

    @Test("customColor round-trips through encode/decode")
    func customColorRoundTrips() throws {
        let pv = PatternView()
        pv.setCustomColor(track: "kick", hex: "#FF6B35")
        let preset = GroovyPreset.from(patternView: pv, engine: SequencerEngine())
        let data = try preset.encode()
        let decoded = try GroovyPreset.decode(from: data)
        let kickTrack = decoded.tracks.first { $0.name == "kick" }
        #expect(kickTrack?.customColor == "#FF6B35",
                "customColor should round-trip; got \(String(describing: kickTrack?.customColor))")
    }

    @Test("Legacy presets without customColor decode with nil")
    func legacyPresetsDecodeWithNilCustomColor() throws {
        // Hand-craft a minimal preset JSON that omits the customColor key
        // from every track. Must include all keys TrackPreset's decoder
        // does not mark decodeIfPresent.
        let legacyJSON = """
        {
          "version": 1,
          "bpm": 120,
          "groove": "Swing 65%",
          "stepCount": 16,
          "tracks": [
            {
              "name": "kick",
              "steps": [false, false, false, false, false, false, false, false,
                        false, false, false, false, false, false, false, false],
              "velocities": [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
              "gain": 1.0,
              "muted": false,
              "patternOffset": 0,
              "panSpread": 0.6,
              "timbreDrift": 0.15,
              "rhythmMode": {"type": "manual"},
              "synthParams": {}
            }
          ]
        }
        """
        let data = legacyJSON.data(using: .utf8)!
        let decoded = try GroovyPreset.decode(from: data)
        for track in decoded.tracks {
            #expect(track.customColor == nil,
                    "Legacy preset without customColor key should decode to nil for \(track.name)")
        }
    }

    @Test("TrackPreset round-trips fx")
    func trackPresetFXRoundTrip() throws {
        var fx = TrackFXUIState()
        fx.filterOn = true
        fx.filterFreq = 900
        let tp = TrackPreset(name: "kick", steps: [true], velocities: [1], gain: 1, muted: false,
                             patternOffset: 0, panSpread: 0, timbreDrift: 0,
                             rhythmMode: RhythmModeCodable(from: .manual),
                             synthParams: [:], engineName: "PitchSweepDrum", fx: fx)
        let data = try JSONEncoder().encode(tp)
        let decoded = try JSONDecoder().decode(TrackPreset.self, from: data)
        #expect(decoded.fx == fx)
    }

    @Test("TrackPreset without fx key decodes with fx == nil")
    func trackPresetLegacyNoFX() throws {
        let json = #"""
        {"name":"kick","steps":[true],"velocities":[1],"gain":1,"muted":false,
         "patternOffset":0,"panSpread":0,"timbreDrift":0,
         "rhythmMode":{"type":"manual"},"synthParams":{},"engineName":"PitchSweepDrum"}
        """#
        let decoded = try JSONDecoder().decode(TrackPreset.self, from: Data(json.utf8))
        #expect(decoded.fx == nil)
    }
}

@Suite("Preset FX persistence")
@MainActor
struct PresetFXPersistenceTests {

    @Test("track FX survive GroovyPreset save and load")
    func fxSurviveSaveLoad() throws {
        let source = SequencerEngine()
        var kickFX = source.patternView.trackFX("kick")
        kickFX.filterOn = true
        kickFX.filterFreq = 750
        source.patternView.setTrackFX("kick", kickFX)
        var hatFX = source.patternView.trackFX("hihat")
        hatFX.reverbType = 2
        hatFX.rvMix = 0.6
        source.patternView.setTrackFX("hihat", hatFX)

        let data = try GroovyPreset.from(patternView: source.patternView, engine: source).encode()
        let target = SequencerEngine()
        target.patternView.loadPreset(try GroovyPreset.decode(from: data))

        #expect(target.patternView.trackFX("kick") == kickFX)
        #expect(target.patternView.trackFX("hihat") == hatFX)
    }

    @Test("loading a preset without fx resets FX to defaults")
    func legacyPresetResetsFX() throws {
        let engine = SequencerEngine()
        var dirty = engine.patternView.trackFX("snare")
        dirty.crushOn = true
        engine.patternView.setTrackFX("snare", dirty)

        var preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
        for i in preset.tracks.indices { preset.tracks[i].fx = nil }
        engine.patternView.loadPreset(preset)

        #expect(engine.patternView.trackFX("snare") == TrackFXUIState())
    }
}

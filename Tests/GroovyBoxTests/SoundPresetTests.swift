import Testing
import Foundation
@testable import GroovyBox

@Suite("SoundPreset")
@MainActor
struct SoundPresetTests {

    @Test("encode/decode round-trip")
    func roundTrip() throws {
        var fx = TrackFXUIState()
        fx.reverbType = 1
        let preset = SoundPreset(name: "Fat Snare", engineName: "DualOscNoise",
                                 synthParams: ["coupling": 0.3], fx: fx)
        let decoded = try SoundPreset.decode(from: preset.encode())
        #expect(decoded == preset)
        #expect(decoded.version == 1)
    }

    @Test("from(patternView:) captures engine, params and FX of the track")
    func capturesTrack() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        pv.loadDefaultsFromEngines()
        var fx = pv.trackFX("snare")
        fx.filterOn = true
        pv.setTrackFX("snare", fx)
        pv.params["snare"]?["coupling"] = 0.42

        let preset = SoundPreset.from(patternView: pv, track: "snare", name: "My Snare")

        #expect(preset.name == "My Snare")
        #expect(preset.engineName == pv.engineName(for: "snare"))
        #expect(preset.synthParams == (pv.params["snare"] ?? [:]))
        #expect(preset.synthParams["coupling"] == 0.42)
        #expect(preset.fx == fx)
    }

    @Test("decoding tolerates missing fx fields and unknown keys")
    func forgivingDecode() throws {
        let json = #"""
        {"version":1,"name":"X","engineName":"DualOscNoise","synthParams":{},
         "fx":{"filterOn":true},"futureField":"ignored"}
        """#
        let decoded = try SoundPreset.decode(from: Data(json.utf8))
        #expect(decoded.fx.filterOn == true)
        #expect(decoded.fx.filterFreq == TrackFXUIState().filterFreq)
    }
}

@Suite("SequencerEngine.applySound")
@MainActor
struct ApplySoundTests {

    @Test("switches engine, merges params, replaces FX")
    func applies() throws {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let pv = engine.patternView
        let target = try #require(SynthEngines.all.first { $0.name == "FM2Op" })
        let someKey = try #require(target.defaultParams.keys.sorted().first)
        let range = try #require(target.paramRanges[someKey])
        let value = (range.lowerBound + range.upperBound) / 2
        var fx = TrackFXUIState()
        fx.crushOn = true
        fx.crushBits = 5
        let sound = SoundPreset(name: "Bell", engineName: target.name,
                                synthParams: [someKey: value, "not_a_real_key": 9], fx: fx)

        let ok = engine.applySound(sound, to: "hihat")

        #expect(ok)
        #expect(pv.engineName(for: "hihat") == target.name)
        let params = try #require(pv.params["hihat"])
        #expect(params[someKey] == value)
        #expect(params["not_a_real_key"] == nil)
        #expect(Set(params.keys) == Set(target.defaultParams.keys))
        #expect(pv.trackFX("hihat") == fx)
        let idx = try #require(Const.tracks.firstIndex(of: "hihat"))
        #expect(engine.testTrackFXStates[idx].crushOn == true)
    }

    @Test("does not leave the old engine's params behind")
    func noStaleParams() throws {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let pv = engine.patternView
        let kickKeys = Set(pv.params["kick"]?.keys.map { $0 } ?? [])
        #expect(!kickKeys.isEmpty)
        let target = try #require(SynthEngines.all.first { $0.name == "MetallicPartials" })
        let sound = SoundPreset(name: "Hat", engineName: target.name, synthParams: [:], fx: TrackFXUIState())
        engine.applySound(sound, to: "kick")
        let stale = kickKeys.subtracting(target.defaultParams.keys)
        #expect(stale.allSatisfy { pv.params["kick"]?[$0] == nil })
    }

    @Test("leaves pattern, mix and LFO bindings untouched")
    func keepsPatternAndMix() throws {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let pv = engine.patternView
        let idx = try #require(pv.pending.trackIndex(for: "snare"))
        pv.setStep(track: "snare", step: 3, active: true)
        pv.setGain(track: "snare", gain: 0.7)
        pv.setPan(track: "snare", pan: -0.4)
        pv.setMuted(track: "snare", muted: true)
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: idx, kind: .filterFreq), amount: 0.3)]
        let before = pv.pending.tracks[idx]

        let other = try #require(SynthEngines.all.first { $0.name != before.engine.name })
        let sound = SoundPreset(name: "S", engineName: other.name, synthParams: [:], fx: TrackFXUIState())
        engine.applySound(sound, to: "snare")
        #expect(pv.pending.tracks[idx].engine.name == other.name)

        let after = pv.pending.tracks[idx]
        #expect(after.steps == before.steps)
        #expect(after.velocities == before.velocities)
        #expect(after.notes == before.notes)
        #expect(after.gain == before.gain)
        #expect(after.pan == before.pan)
        #expect(after.panSpread == before.panSpread)
        #expect(after.timbreDrift == before.timbreDrift)
        #expect(after.muted == before.muted)
        #expect(after.soloed == before.soloed)
        #expect(after.displayName == before.displayName)
        #expect(after.customColor == before.customColor)
        #expect(engine.lfos[0].bindings.count == 1)
    }

    @Test("unknown engine changes nothing and returns false")
    func unknownEngine() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let pv = engine.patternView
        let engineBefore = pv.engineName(for: "clap")
        let paramsBefore = pv.params["clap"]
        let fxBefore = pv.trackFX("clap")
        var fx = TrackFXUIState()
        fx.filterOn = true
        let sound = SoundPreset(name: "?", engineName: "EngineFromTheFuture", synthParams: ["x": 1], fx: fx)

        #expect(engine.applySound(sound, to: "clap") == false)
        #expect(pv.engineName(for: "clap") == engineBefore)
        #expect(pv.params["clap"] == paramsBefore)
        #expect(pv.trackFX("clap") == fxBefore)
    }

    @Test("hostile synth param values are clamped into range")
    func hostileParams() throws {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let target = try #require(SynthEngines.all.first { $0.name == "FM2Op" })
        let range = try #require(target.paramRanges["fm_pitch"])
        let sound = SoundPreset(name: "Evil", engineName: target.name,
                                synthParams: ["fm_pitch": 1e300], fx: TrackFXUIState())
        #expect(engine.applySound(sound, to: "kick"))
        let v = try #require(engine.patternView.params["kick"]?["fm_pitch"])
        #expect(range.contains(v))
    }
}

@Suite("SynthEngine.sanitisedParams")
@MainActor
struct SynthParamSanitisingTests {

    @Test("clamps, maps non-finite to default, drops unknown keys")
    func sanitises() throws {
        let fm = try #require(SynthEngines.all.first { $0.name == "FM2Op" })
        let range = try #require(fm.paramRanges["fm_pitch"])
        let out = fm.sanitisedParams([
            "fm_pitch": 1e300,
            "fm_drive": .nan,
            "fm_hp": .infinity,
            "op1_level": -5,
            "mystery": 1e300
        ])
        #expect(out["fm_pitch"] == range.upperBound)
        #expect(out["fm_drive"] == fm.defaultParams["fm_drive"])
        #expect(out["fm_hp"] == fm.defaultParams["fm_hp"])
        #expect(out["op1_level"] == fm.paramRanges["op1_level"]?.lowerBound)
        #expect(out["mystery"] == nil)
    }

    @Test("loadPreset clamps hostile synth params")
    func loadPresetClamps() throws {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let fm = try #require(SynthEngines.all.first { $0.name == "FM2Op" })
        let range = try #require(fm.paramRanges["fm_pitch"])
        var preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
        let i = try #require(preset.tracks.firstIndex { $0.name == "kick" })
        preset.tracks[i].engineName = fm.name
        preset.tracks[i].synthParams = ["fm_pitch": 1e300]
        let decoded = try GroovyPreset.decode(from: preset.encode())

        engine.patternView.loadPreset(decoded)

        let v = try #require(engine.patternView.params["kick"]?["fm_pitch"])
        #expect(range.contains(v))
    }
}

@Suite("SoundPresetMenu grouping")
struct SoundPresetMenuGroupingTests {
    private func s(_ name: String, _ engine: String) -> SoundPreset {
        SoundPreset(name: name, engineName: engine, synthParams: [:], fx: TrackFXUIState())
    }

    @Test("groups by engine in engine-picker order, unknown engines separate")
    func grouping() {
        let engines = SynthEngines.all
        let first = engines[0].name
        let second = engines[1].name
        let sounds = [s("b", second), s("a", first), s("z", "Nope"), s("c", first)]

        let result = SoundPresetMenu.grouped(sounds, engines: engines)

        #expect(result.available.map(\.engineName) == [first, second])
        #expect(result.available[0].sounds.map(\.name) == ["a", "c"])
        #expect(result.available[1].sounds.map(\.name) == ["b"])
        #expect(result.unavailable.map(\.name) == ["z"])
    }

    @Test("engines without sounds are omitted")
    func omitsEmpty() {
        let result = SoundPresetMenu.grouped([], engines: SynthEngines.all)
        #expect(result.available.isEmpty)
        #expect(result.unavailable.isEmpty)
    }

    @Test("humanisedIdentifier splits CamelCase")
    func humanise() {
        #expect("PitchSweepDrum".humanisedIdentifier == "Pitch Sweep Drum")
        #expect("FM2Op".humanisedIdentifier == "FM2 Op")
        #expect("VOSIM".humanisedIdentifier == "VOSIM")
    }
}

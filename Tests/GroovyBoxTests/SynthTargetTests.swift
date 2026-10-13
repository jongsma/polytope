import Testing
import Foundation
@testable import GroovyBox

@Suite("Synth LFO targets")
struct SynthTargetTests {

    @Test("synth binding round-trips; old-format targets encode unchanged")
    func codable() throws {
        let t = LFOTarget(trackIndex: 3, kind: .synth, param: "wg_brightness")
        let back = try JSONDecoder().decode(LFOTarget.self, from: JSONEncoder().encode(t))
        #expect(back == t)
        #expect(back.synthSlot == -1, "slot is transient, resolved after load")
        let legacy = LFOTarget(trackIndex: 1, kind: .filterFreq)
        let json = String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self)
        #expect(!json.contains("param"))
        #expect(!json.contains("synthSlot"))
    }

    @Test("old-format JSON decodes with param nil")
    func legacyDecode() throws {
        let json = #"{"trackIndex":2,"kind":"rvMix"}"#
        let t = try JSONDecoder().decode(LFOTarget.self, from: Data(json.utf8))
        #expect(t == LFOTarget(trackIndex: 2, kind: .rvMix))
        #expect(t.param == nil)
        #expect(t.synthSlot == -1)
    }

    @Test("equality and hashing ignore the transient slot")
    func equalityIgnoresSlot() {
        let a = LFOTarget(trackIndex: 1, kind: .synth, param: "wg_hp")
        var b = a
        b.synthSlot = 10
        #expect(a == b)
        #expect(a.hashValue == b.hashValue)
        #expect(a != LFOTarget(trackIndex: 1, kind: .synth, param: "wg_mix"))
    }

    @Test("ModTarget indices stay contiguous with synth at 46")
    func indices() {
        #expect(ModTarget.count == 47)
        #expect(ModTarget.synth.index == 46)
        #expect(ModTarget.allCases.count == 47)
    }

    @Test("synth offsets accumulate into the synth region only")
    func table() {
        let t = ModOffsetTable(trackCount: 6)
        t.addSynth(0.25, track: 2, slot: 3)
        #expect(t.synthOffset(track: 2, slot: 3) == 0.25)
        #expect(!t.modulation(track: 2).hasAnyOffset, "FX view does not see synth slots")
    }

    @Test("synthBase rows are stride apart, as gdsp_render reads them")
    func synthBaseLayout() {
        let t = ModOffsetTable(trackCount: 6)
        #expect(t.stride == ModTarget.count + ModOffsetTable.synthSlotCount)
        t.addSynth(0.5, track: 4, slot: 31)
        t.add(0.75, track: 4, target: .panSpread)
        let base = t.synthBase()
        #expect(base[4 * t.stride + 31] == 0.5)
        #expect(t.offset(track: 4, target: .panSpread) == 0.75)
        #expect(t.synthOffset(track: 4, slot: 0) == 0)
        t.addSynth(1, track: 6, slot: 0)
        t.addSynth(1, track: 0, slot: 32)
        #expect(t.synthOffset(track: 6, slot: 0) == 0)
        #expect(t.synthOffset(track: 0, slot: 32) == 0)
    }

    @Test("accumulateLFOs routes a synth binding by its resolved slot")
    @MainActor
    func routing() {
        let t = ModOffsetTable(trackCount: 6)
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        var target = LFOTarget(trackIndex: 1, kind: .synth, param: "wg_damping")
        target.synthSlot = 3
        lfo.bindings = [LFOBinding(target: target, depth: 0.5)]
        accumulateLFOs(lfos: [lfo], table: t, frameCount: 512, bpm: 120)
        #expect(t.synthOffset(track: 1, slot: 3) == -0.5)
    }

    @Test("an unresolved synth binding writes nothing")
    @MainActor
    func unresolvedIsSilent() {
        let t = ModOffsetTable(trackCount: 6)
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: 1, kind: .synth, param: "nope"), depth: 0.5)]
        accumulateLFOs(lfos: [lfo], table: t, frameCount: 512, bpm: 120)
        for s in 0..<ModOffsetTable.synthSlotCount { #expect(t.synthOffset(track: 1, slot: s) == 0) }
        #expect(!t.modulation(track: 1).hasAnyOffset)
    }

    @Test("monitor publishes synth slots")
    func monitor() {
        let t = ModOffsetTable(trackCount: Const.tracks.count)
        t.addSynth(-0.3, track: 2, slot: 5)
        let m = ModulationMonitorState()
        m.publish(from: t)
        #expect(m.read(trackIndex: 2, synthSlot: 5) == -0.3)
        #expect(m.read(trackIndex: 2, synthSlot: -1) == 0)
        #expect(m.read(trackIndex: 2, kind: .panSpread) == 0)
    }

    @Test("resolveSynthSlots maps keys to the engine's slot order")
    @MainActor
    func resolve() {
        let engine = SequencerEngine()
        let name = Const.tracks[1]
        engine.patternView.setEngine(track: name, engine: WaveguideEngine())
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: 1, kind: .synth, param: "wg_hp"), depth: 0.5)]
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthSlot == 10)
    }

    @Test("sound preset engine change deactivates a binding to a missing key")
    @MainActor
    func soundPresetEngineChangeDeactivatesBinding() {
        let engine = SequencerEngine()
        let name = Const.tracks[1]
        engine.patternView.setEngine(track: name, engine: WaveguideEngine())
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: 1, kind: .synth, param: "wg_hp"), depth: 0.5)]
        engine.resolveSynthSlots()
        let sound = SoundPreset(name: "kick", engineName: PitchSweepDrum().name,
                                synthParams: PitchSweepDrum().defaultParams, fx: TrackFXUIState())
        #expect(engine.applySound(sound, to: name))
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].target.synthSlot == -1)

        // No audio effect: the inactive binding writes nothing.
        engine.lfos[0].enabled = true
        let t = ModOffsetTable(trackCount: Const.tracks.count)
        accumulateLFOs(lfos: engine.lfos, table: t, frameCount: 512, bpm: 120)
        for s in 0..<ModOffsetTable.synthSlotCount { #expect(t.synthOffset(track: 1, slot: s) == 0) }
    }

    @Test("setEngine and assign commit resolve the slot")
    @MainActor
    func callSites() {
        let engine = SequencerEngine()
        let name = Const.tracks[2]
        engine.setEngine(track: name, engine: WaveguideEngine())
        engine.modAssign.begin(forLFOIndex: 1)
        engine.modAssign.commit(target: LFOTarget(trackIndex: 2, kind: .synth, param: "wg_brightness"),
                                       on: engine)
        #expect(engine.lfos[1].bindings.first?.target.synthSlot == 2)
        engine.setEngine(track: name, engine: PitchSweepDrum())
        #expect(engine.lfos[1].bindings.first?.target.synthSlot == -1)
        engine.setEngine(track: name, engine: WaveguideEngine())
        #expect(engine.lfos[1].bindings.first?.target.synthSlot == 2)
    }

    @Test("monitor lookup matches synth bindings by key")
    @MainActor
    func lookup() {
        let engine = SequencerEngine()
        engine.setEngine(track: Const.tracks[1], engine: WaveguideEngine())
        engine.lfos[0].enabled = true
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: 1, kind: .synth, param: "wg_hp"), depth: 0.4)]
        engine.resolveSynthSlots()
        let hit = engine.modulationLookup(trackIndex: 1, synthParam: "wg_hp")()
        #expect(hit?.bound == true)
        #expect(hit?.range == 0.4)
        let miss = engine.modulationLookup(trackIndex: 1, synthParam: "wg_mix")()
        #expect(miss?.bound == false)
    }
}

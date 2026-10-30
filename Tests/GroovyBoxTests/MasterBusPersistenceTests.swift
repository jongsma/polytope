import Testing
import Foundation
@testable import GroovyBox

/// Master-bus dynamics (compressor, limiter) and analog stages (tape,
/// transformer, valve, console bus) are saved in `.groovy` presets and the
/// last session, and a load reaches the engine caches the chain plays from.
@Suite("Master bus persistence")
@MainActor
struct MasterBusPersistenceTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Non-default dynamics, as the DYNAMICS panel pushes them.
    private var customDynamics: DynamicsUIState {
        var d = DynamicsUIState()
        d.threshold = -20; d.ratio = 8; d.attack = 10; d.release = 300
        d.makeup = 4; d.mix = 0.5; d.ceiling = -2; d.drive = 6; d.bypassed = true
        return d
    }

    /// Non-default analog stages, as the analog sections push them.
    private var customAnalog: MasterAnalogUIState {
        var a = MasterAnalogUIState()
        a.tapeBypass = false; a.tapeDrive = 3; a.tapeSpeed = 2; a.tapeNoise = 0.01
        a.xformBypass = false; a.xformCore = 2; a.xformHP = 60
        a.valveBypass = false; a.valveDrive = 4; a.valveSagRel = 500
        a.busBypass = false; a.busChannels = 48; a.busAirGain = -2
        return a
    }

    private func configuredSource() -> SequencerEngine {
        let source = SequencerEngine()
        source.setDynamicsParams(customDynamics.toParams())
        source.setAnalogParams(customAnalog.toParams())
        return source
    }

    private func bypassed<T: MasterBusEffect>(_ engine: SequencerEngine, _ type: T.Type) -> Bool? {
        engine.masterBusChain.effects.first { $0 is T }?.bypass
    }

    @Test("dynamics and analog stages survive session save and restore")
    func sessionRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = configuredSource()
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = SequencerEngine()
        let preset = try SessionPersistence.loadPreset(from: dir)
        SessionPersistence.applyLoaded(preset, to: target, limiterCeiling: -0.3)

        #expect(DynamicsUIState(fromParams: target.dynamicsParamsCache) == customDynamics)
        #expect(MasterAnalogUIState(fromParams: target.analogParamsCache) == customAnalog)

        // The chain the transport builds plays the loaded stage state.
        target.prepareTransport(limiterCeiling: -0.3)
        #expect(bypassed(target, BusCompressor.self) == true)
        #expect(bypassed(target, TapeMachine.self) == false)
        #expect(bypassed(target, TransformerSaturation.self) == false)
        #expect(bypassed(target, ValveAmplifier.self) == false)
        #expect(bypassed(target, ConsoleBusAccumulation.self) == false)
    }

    @Test("a .groovy preset round-trips the master bus through JSON")
    func presetRoundTrip() throws {
        let source = configuredSource()
        let data = try GroovyPreset.from(patternView: source.patternView, engine: source).encode()
        let target = SequencerEngine()
        SessionPersistence.applyLoaded(try GroovyPreset.decode(from: data), to: target, limiterCeiling: nil)
        #expect(target.dynamicsParamsCache == source.dynamicsParamsCache)
        #expect(target.analogParamsCache == source.analogParamsCache)
    }

    @Test("a loaded limiter ceiling reaches the live limiter while playing")
    func loadedCeilingReachesLimiter() throws {
        let source = SequencerEngine()
        var d = DynamicsUIState()
        d.ceiling = -3
        d.bypassed = true   // compressor out, so only the limiter holds the peak
        source.setDynamicsParams(d.toParams())
        let preset = GroovyPreset.from(patternView: source.patternView, engine: source)

        let target = SequencerEngine()
        target.setDynamicsParams(["comp_bypass": 1])
        target.prepareTransport(limiterCeiling: -0.3)   // chain already running
        SessionPersistence.applyLoaded(preset, to: target, limiterCeiling: -0.3)

        var left = [Float](repeating: 1.2, count: 8192)
        var right = left
        target.masterBusChain.process(left: &left, right: &right, frameCount: 8192, sampleRate: 44100)
        let ceiling = pow(Float(10), Float(-3) / 20)
        #expect((left[4096...].max() ?? 1) <= ceiling + 0.01)
    }

    @Test("an untouched limiter ceiling is not saved, so the listener's safety ceiling holds")
    func untouchedCeilingNotSaved() throws {
        let source = SequencerEngine()
        source.setAnalogParams(customAnalog.toParams())
        let preset = GroovyPreset.from(patternView: source.patternView, engine: source)
        #expect(preset.masterBus?.dynamics["lim_ceiling"] == nil)
        #expect(preset.masterBus?.dynamics["comp_ratio"] == 4)

        let target = SequencerEngine()
        var d = DynamicsUIState()
        d.ceiling = -2.5
        target.setDynamicsParams(d.toParams())
        SessionPersistence.applyLoaded(preset, to: target, limiterCeiling: -1)
        #expect(target.dynamicsParamsCache["lim_ceiling"] == nil)
        #expect(DynamicsUIState(fromParams: target.dynamicsParamsCache, defaultCeiling: -1).ceiling == -1)
    }

    @Test("a file without masterBus loads the default master bus")
    func oldFileLoadsDefaults() throws {
        let json = """
        {
            "version": 1, "bpm": 120, "groove": "Straight", "stepCount": 16,
            "tracks": [{
                "name": "kick",
                "steps": [true,false,false,false,true,false,false,false,true,false,false,false,true,false,false,false],
                "velocities": [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
                "gain": 1.0, "muted": false, "patternOffset": 0, "panSpread": 0.6,
                "timbreDrift": 0.15, "rhythmMode": {"type": "manual"}, "synthParams": {}
            }]
        }
        """
        let preset = try GroovyPreset.decode(from: Data(json.utf8))
        #expect(preset.masterBus == nil)

        let target = configuredSource()   // previous pattern's master bus must not leak
        SessionPersistence.applyLoaded(preset, to: target, limiterCeiling: -0.3)
        #expect(DynamicsUIState(fromParams: target.dynamicsParamsCache) == DynamicsUIState())
        #expect(target.dynamicsParamsCache["lim_ceiling"] == nil)
        #expect(MasterAnalogUIState(fromParams: target.analogParamsCache) == MasterAnalogUIState())
        target.prepareTransport(limiterCeiling: -0.3)
        #expect(bypassed(target, BusCompressor.self) == false)
        #expect(bypassed(target, TapeMachine.self) == true)
        #expect(bypassed(target, ValveAmplifier.self) == true)
    }

    @Test("out-of-range master bus values are clamped on load")
    func clampsOnLoad() throws {
        let json = """
        {
            "version": 1, "bpm": 120, "groove": "Straight", "stepCount": 16, "tracks": [],
            "masterBus": {
                "dynamics": {"comp_ratio": 500, "lim_ceiling": -40, "comp_mix": -1, "comp_bypass": 7, "nope": 3},
                "analog": {"tape_drive": 99, "tape_speed": 1.6, "xform_core": 12, "valve_tube": -4,
                           "bus_air_freq": 1, "bus_bypass": 0.2, "valve_sag_rel": 1e9}
            }
        }
        """
        let preset = try GroovyPreset.decode(from: Data(json.utf8))
        let target = SequencerEngine()
        SessionPersistence.applyLoaded(preset, to: target, limiterCeiling: nil)
        let dyn = target.dynamicsParamsCache
        let ana = target.analogParamsCache
        #expect(dyn["comp_ratio"] == 20)
        #expect(dyn["lim_ceiling"] == -3)
        #expect(dyn["comp_mix"] == 0)
        #expect(dyn["comp_bypass"] == 1)
        #expect(dyn["nope"] == nil)
        #expect(ana["tape_drive"] == 4)
        #expect(ana["tape_speed"] == 2)
        #expect(ana["xform_core"] == 3)
        #expect(ana["valve_tube"] == 0)
        #expect(ana["bus_air_freq"] == 8000)
        #expect(ana["bus_bypass"] == 0)
        #expect(ana["valve_sag_rel"] == 1000)
    }

    @Test("a load tells the open master panels to re-read the engine")
    func loadBumpsGeneration() throws {
        let source = configuredSource()
        let preset = GroovyPreset.from(patternView: source.patternView, engine: source)
        let target = SequencerEngine()
        let before = target.masterBusLoadGeneration
        SessionPersistence.applyLoaded(preset, to: target, limiterCeiling: nil)
        #expect(target.masterBusLoadGeneration != before)
    }
}

@Suite("Master bus panel ceiling and key sets")
@MainActor
struct MasterBusPanelCeilingTests {
    @Test("a compressor push after hydrating leaves the uncached ceiling out")
    func compressorPushKeepsCeilingOut() {
        let engine = SequencerEngine()
        engine.applyMasterBus(nil, preferenceLimiterCeiling: -1)
        var s = DynamicsUIState(fromParams: engine.dynamicsParamsCache, defaultCeiling: -1)
        s.ratio = 8
        s.bypassed = true
        engine.setDynamicsParams(s.panelParams(cached: engine.dynamicsParamsCache, defaultCeiling: -1))
        #expect(engine.dynamicsParamsCache["comp_ratio"] == 8)
        #expect(engine.dynamicsParamsCache["lim_ceiling"] == nil)
        #expect(engine.persistedMasterBus().dynamics["lim_ceiling"] == nil)
    }

    @Test("a CEILING move away from the preference is cached and saved")
    func ceilingDragAddsKey() {
        let engine = SequencerEngine()
        var s = DynamicsUIState(fromParams: engine.dynamicsParamsCache, defaultCeiling: -1)
        s.ceiling = -2
        engine.setDynamicsParams(s.panelParams(cached: engine.dynamicsParamsCache, defaultCeiling: -1))
        #expect(engine.dynamicsParamsCache["lim_ceiling"] == -2)
        // Once cached, it stays in every push, even back at the preference.
        s.ceiling = -1
        engine.setDynamicsParams(s.panelParams(cached: engine.dynamicsParamsCache, defaultCeiling: -1))
        #expect(engine.dynamicsParamsCache["lim_ceiling"] == -1)
    }

    @Test("dynamics ranges cover exactly the DYNAMICS panel's keys")
    func dynamicsKeySet() {
        #expect(Set(DynamicsUIState().toParams().keys) == Set(MasterBusPreset.dynamicsRanges.keys))
    }

    @Test("analog ranges cover exactly the analog sections' keys")
    func analogKeySet() {
        #expect(Set(MasterAnalogUIState().toParams().keys) == Set(MasterBusPreset.analogRanges.keys))
    }

    @Test("every master-bus effect parameter has a load range")
    func effectKeysCovered() {
        let engine = SequencerEngine()
        engine.rebuildMasterChain()
        let ranged = Set(MasterBusPreset.dynamicsRanges.keys).union(MasterBusPreset.analogRanges.keys)
        for effect in engine.masterBusChain.effects {
            let missing = Set(effect.defaultParams.keys).subtracting(ranged)
            #expect(missing.isEmpty, "\(effect.name) params without a load range: \(missing)")
        }
    }
}

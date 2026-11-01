import Testing
import Foundation
@testable import GroovyBox

/// Filter parameter model (spec 2026-10-17-track-filter-design).
@Suite("Filter params")
@MainActor
struct FilterParamsTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("the exponential curve gives equal travel per octave")
    func exponentialCurve() {
        let r = 20.0...20000.0
        let mid = ParamCurve.denormalise(0.5, range: r, curve: ParamCurve.exponential)
        #expect(abs(mid - sqrt(20 * 20000)) < 0.01)
        for hz in [20.0, 100, 1000, 5000, 20000] {
            let n = ParamCurve.normalise(hz, range: r, curve: ParamCurve.exponential)
            #expect(abs(ParamCurve.denormalise(n, range: r, curve: ParamCurve.exponential) - hz) < 1e-6 * hz)
        }
        #expect(ParamCurve.normalise(10, range: r, curve: ParamCurve.exponential) == 0)
        #expect(ParamCurve.normalise(.nan, range: r, curve: ParamCurve.exponential) == 0)
    }

    @Test("FREQ is exponential and DRIVE is a filter target")
    func targets() throws {
        let f = try #require(ModTarget.filterFreq.knob())
        #expect(f.range == 20...20000 && f.curve == ParamCurve.exponential)
        let d = try #require(ModTarget.filterDrive.knob())
        #expect(d.range == 0...1 && d.curve == 1)
        #expect(ModTarget.filterDrive.group == .filter)
        #expect(ModTarget.filterDrive.rawValue == "filterDrive")
        #expect(ModTarget.filterDrive.displayName == "Filter drive")
        #expect(ModTarget.count == ModTarget.allCases.count)
    }

    @Test("binding DRIVE in assign mode switches a bypassed filter on")
    func driveBindingEnablesFilter() {
        let engine = SequencerEngine()
        #expect(engine.patternView.trackFX("kick").filterOn == false)
        engine.modAssign.begin(forLFOIndex: 0)
        engine.modAssign.commit(target: LFOTarget(trackIndex: 0, kind: .filterDrive), on: engine)
        #expect(engine.lfos[0].bindings.first?.target.kind == .filterDrive)
        #expect(engine.patternView.trackFX("kick").filterOn == true)
    }

    @Test("old FX JSON loads with DRIVE 0; NOTCH survives the clamp")
    func uiStateDecode() throws {
        var fx = TrackFXUIState()
        fx.filterType = 3
        fx.filterDrive = 0.4
        let back = try JSONDecoder().decode(TrackFXUIState.self, from: JSONEncoder().encode(fx))
        #expect(back.clampedToUIRanges().filterType == 3)
        #expect(back.filterDrive == 0.4)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(fx)) as? [String: Any])
        json.removeValue(forKey: "filterDrive")
        let old = try JSONDecoder().decode(TrackFXUIState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.filterDrive == 0)
        var wild = TrackFXUIState()
        wild.filterDrive = 7
        #expect(wild.clampedToUIRanges().filterDrive == 1)
    }

    @Test("old FX JSON loads SVF, 12 dB, BASS 1 and the processor sees the same")
    func oldPresetDefaults() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(TrackFXUIState())) as? [String: Any])
        for k in ["filterModel", "filterSlope", "filterBass"] { json.removeValue(forKey: k) }
        let old = try JSONDecoder().decode(TrackFXUIState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.filterModel == 0 && old.filterSlope == 0 && old.filterBass == 1)
        let p = FXProcessor.filterParams(state: old.toFXState(), modulation: nil)
        #expect(p.model == 0 && p.slope == 0 && p.bass == 1)
        var wild = TrackFXUIState()
        wild.filterModel = 5; wild.filterSlope = -2; wild.filterBass = 9
        let c = wild.clampedToUIRanges()
        #expect(c.filterModel == 2 && c.filterSlope == 0 && c.filterBass == 1)
    }

    @Test("old FX JSON has voice CLIP, model 2 loads, voice clamps to 0...1")
    func screamPresetDefaults() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(TrackFXUIState())) as? [String: Any])
        json.removeValue(forKey: "filterVoice")
        json["filterModel"] = 2
        let old = try JSONDecoder().decode(TrackFXUIState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.filterVoice == 0 && old.filterModel == 2)
        let p = FXProcessor.filterParams(state: old.toFXState(), modulation: nil)
        #expect(p.model == 2 && p.voice == 0)
        json["filterVoice"] = 5
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.filterVoice == 1)
        var wild = TrackFXUIState()
        wild.filterVoice = 5
        #expect(wild.clampedToUIRanges().filterVoice == 1)
        wild.filterVoice = -3
        #expect(wild.clampedToUIRanges().filterVoice == 0)
    }

    @Test("scream model and voice round-trip per track and master, from an old ladder state")
    @MainActor
    func screamStateRoundTrip() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(TrackFXUIState())) as? [String: Any])
        json.removeValue(forKey: "filterVoice")
        json["filterModel"] = 1
        var t = try JSONDecoder().decode(TrackFXUIState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(t.filterVoice == 0)
        t.filterOn = true; t.filterModel = 2; t.filterVoice = 1
        var m = t
        m.filterVoice = 0
        let src = SequencerEngine()
        src.patternView.setTrackFX("kick", t)
        src.patternView.setTrackFX(PatternView.masterFXKey, m)
        let preset = GroovyPreset.from(patternView: src.patternView, engine: src)
        let back = try GroovyPreset.decode(from: preset.encode())
        let dst = SequencerEngine()
        dst.patternView.loadPreset(back)
        let k = dst.patternView.trackFX("kick")
        #expect(k.filterModel == 2 && k.filterVoice == 1)
        let mm = dst.patternView.trackFX(PatternView.masterFXKey)
        #expect(mm.filterModel == 2 && mm.filterVoice == 0)
        #expect(dst.patternView.trackFX("snare").filterVoice == 0)
        // The engine's own copy (SequencerEngine.applyTrackFX) must carry it too.
        dst.applyAllTrackFX()
        let ki = try #require(Const.tracks.firstIndex(of: "kick"))
        let published = dst.testTrackFXStates[ki]
        #expect(published.filterModel == 2 && published.filterVoice == 1)
    }

    @Test("ladder model, slope and bass round-trip per track and for the master")
    @MainActor
    func ladderStateRoundTrip() throws {
        let src = SequencerEngine()
        var t = TrackFXUIState()
        t.filterOn = true; t.filterModel = 1; t.filterSlope = 1; t.filterBass = 0.3
        src.patternView.setTrackFX("kick", t)
        var m = TrackFXUIState()
        m.filterOn = true; m.filterModel = 0; m.filterSlope = 1
        src.patternView.setTrackFX(PatternView.masterFXKey, m)
        let preset = GroovyPreset.from(patternView: src.patternView, engine: src)
        let back = try GroovyPreset.decode(from: preset.encode())
        let dst = SequencerEngine()
        dst.patternView.loadPreset(back)
        let k = dst.patternView.trackFX("kick")
        #expect(k.filterModel == 1 && k.filterSlope == 1 && abs(k.filterBass - 0.3) < 1e-9)
        let mm = dst.patternView.trackFX(PatternView.masterFXKey)
        #expect(mm.filterModel == 0 && mm.filterSlope == 1 && mm.filterBass == 1)
        #expect(dst.patternView.trackFX("snare").filterModel == 0)
    }

    @Test("SLOPE jumps to the native slope only from the MODEL and VOICE menus")
    @MainActor
    func slopeJumpOnlyFromMenu() throws {
        var s = TrackFXUIState()
        s.filterOn = true
        // MODEL menu.
        let ladder = s.selectingModel(1)
        #expect(ladder.filterModel == 1 && ladder.filterSlope == 1)
        s.filterVoice = 1
        let scream = s.selectingModel(2)
        #expect(scream.filterModel == 2 && scream.filterSlope == 1)  // DIODE
        s.filterVoice = 0
        #expect(s.selectingModel(2).filterSlope == 0)                 // CLIP
        var svf = ladder
        svf.filterSlope = 1
        #expect(svf.selectingModel(0).filterSlope == 1)              // SVF leaves it
        svf.filterSlope = 0
        #expect(svf.selectingModel(0).filterSlope == 0)
        // VOICE menu.
        var sc = scream
        sc.filterVoice = 0
        sc.filterSlope = 0
        #expect(sc.selectingVoice(1).filterSlope == 1 && sc.selectingVoice(1).filterVoice == 1)
        sc.filterVoice = 1
        sc.filterSlope = 1
        #expect(sc.selectingVoice(0).filterSlope == 0 && sc.selectingVoice(0).filterVoice == 0)
        // Re-picking the current model or voice does not re-fire the jump.
        var user12 = ladder
        user12.filterSlope = 0
        #expect(user12.selectingModel(1).filterSlope == 0)
        var diode12 = scream
        diode12.filterSlope = 0
        #expect(diode12.selectingVoice(diode12.filterVoice).filterSlope == 0)
        // The real binding path.
        let e = SequencerEngine()
        let pv = e.patternView
        var b = TrackFXUIState()
        b.filterOn = true
        pv.setTrackFX("kick", b)
        pv.filterModelBinding("kick").wrappedValue = 1
        #expect(pv.trackFX("kick").filterModel == 1 && pv.trackFX("kick").filterSlope == 1)
        var t0 = pv.trackFX("kick"); t0.filterSlope = 0; pv.setTrackFX("kick", t0)
        pv.filterModelBinding("kick").wrappedValue = 1
        #expect(pv.trackFX("kick").filterSlope == 0)
        pv.filterModelBinding("kick").wrappedValue = 2
        #expect(pv.trackFX("kick").filterSlope == 0)  // CLIP
        pv.filterVoiceBinding("kick").wrappedValue = 1
        #expect(pv.trackFX("kick").filterSlope == 1)
        pv.filterModelBinding("kick").wrappedValue = 0
        #expect(pv.trackFX("kick").filterSlope == 1)
        // The user can change SLOPE afterwards: no other path rewrites it.
        var user = ladder
        user.filterSlope = 0
        #expect(user.filterSlope == 0)

        // A saved LADDER at SLOPE 12 survives save / load and the engine push.
        let src = SequencerEngine()
        var t = TrackFXUIState()
        t.filterOn = true; t.filterModel = 1; t.filterSlope = 0
        var m = t
        m.filterModel = 2; m.filterVoice = 1; m.filterSlope = 0
        src.patternView.setTrackFX("kick", t)
        src.patternView.setTrackFX(PatternView.masterFXKey, m)
        let back = try GroovyPreset.decode(from: GroovyPreset.from(patternView: src.patternView, engine: src).encode())
        let dst = SequencerEngine()
        dst.patternView.loadPreset(back)
        #expect(dst.patternView.trackFX("kick").filterSlope == 0)
        #expect(dst.patternView.trackFX("kick").filterModel == 1)
        #expect(dst.patternView.trackFX(PatternView.masterFXKey).filterSlope == 0)
        dst.applyAllTrackFX()
        let ki = try #require(Const.tracks.firstIndex(of: "kick"))
        #expect(dst.testTrackFXStates[ki].filterSlope == 0 && dst.testTrackFXStates[ki].filterModel == 1)
    }

    @Test("FILTER BASS is a mappable filter target and modulates bass")
    func filterBassTarget() throws {
        #expect(ModTarget.filterBass.index == 48 && ModTarget.count == 49)
        #expect(ModTarget.filterBass.group == .filter)
        #expect(ModTarget.filterBass.displayName == "Filter bass")
        #expect(ModTarget.filterBass.knob()?.range == 0...1)
        var st = FXState()
        st.filterBass = 1
        let table = ModOffsetTable(trackCount: 1)
        table.zero()
        table.add(-0.5, track: 0, target: .filterBass)
        #expect(FXProcessor.filterParams(state: st, modulation: table.modulation(track: 0)).bass == 0.5)
    }

    @Test("a converted FREQ amount reaches the same Hz on the new curve")
    func convertAmount() {
        let old = 20.0...20000.0
        for (base, amount) in [(1000.0, 0.2), (1000.0, -0.15), (200.0, 0.5), (8000.0, 0.3)] {
            let nOld = ParamCurve.normalise(base, range: old, curve: 2)
            let wantHz = ParamCurve.denormalise(nOld + amount, range: old, curve: 2)
            let a = ParamMigration.convertFilterFreqAmount(amount, base: base)
            let nNew = ParamCurve.normalise(base, range: old, curve: ParamCurve.exponential)
            let gotHz = ParamCurve.denormalise(nNew + a, range: old, curve: ParamCurve.exponential)
            #expect(abs(gotHz - wantHz) < 0.01 * wantHz, "base \(base) amount \(amount): \(gotHz) vs \(wantHz)")
            #expect(a >= -1 && a <= 1)
        }
    }

    @Test("an old file's FREQ bindings convert once; a re-saved file does not convert again")
    func migrationRunsOnce() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = SequencerEngine()
        var fx = source.patternView.trackFX("kick")
        fx.filterFreq = 1000
        source.patternView.setTrackFX("kick", fx)
        source.lfos[0].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: 0.2),
            LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterRes), amount: 0.2),
        ]
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        // Re-saved by this build: carries filterCurve 2, no conversion.
        let fresh = try SessionPersistence.loadPreset(from: dir)
        #expect(fresh.filterCurve == 2)
        let a = SequencerEngine()
        a.patternView.loadPreset(fresh)
        SessionPersistence.applyLFOs(from: fresh, to: a)
        #expect(a.lfos[0].bindings[0].amount == 0.2)

        // The same file without the marker is an old file: FREQ converts, RES does not.
        var old = fresh
        old.filterCurve = nil
        let b = SequencerEngine()
        b.patternView.loadPreset(old)
        SessionPersistence.applyLFOs(from: old, to: b)
        let want = ParamMigration.convertFilterFreqAmount(0.2, base: 1000)
        #expect(abs(b.lfos[0].bindings[0].amount - want) < 1e-12)
        #expect(b.lfos[0].bindings[1].amount == 0.2)
    }

    private static let oldSession = """
    {
      "version": 1,
      "bpm": 120,
      "groove": "Straight",
      "stepCount": 16,
      "tracks": [{
        "name": "kick",
        "steps": [true,false,false,false,false,false,false,false,false,false,false,false,false,false,false,false],
        "velocities": [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
        "gain": 1.0,
        "muted": false,
        "patternOffset": 0,
        "panSpread": 0.6,
        "timbreDrift": 0.15,
        "rhythmMode": {"type": "manual"},
        "synthParams": {},
        "fx": {"filterFreq": 400}
      }],
      "lfos": [{
        "enabled": true,
        "rateHz": 1.0,
        "shape": "sine",
        "bindings": [
          {"target": {"trackIndex": 0, "kind": "filterFreq"}, "amount": 0.2},
          {"target": {"trackIndex": 0, "kind": "filterRes"}, "amount": 0.2}
        ]
      }]
    }
    """

    @Test("an old file's JSON converts FREQ bindings once; re-saving does not convert again")
    func migrationRunsOnceFromJSON() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(Self.oldSession.utf8).write(to: dir.appendingPathComponent("last-session.groovy"))

        let old = try SessionPersistence.loadPreset(from: dir)
        try #require(old.filterCurve == nil)
        let b = SequencerEngine()
        SessionPersistence.applyLoaded(old, to: b, limiterCeiling: nil)
        let want = ParamMigration.convertFilterFreqAmount(0.2, base: 400)
        #expect(abs(want - 0.2) > 1e-3)                       // the conversion is not a no-op
        #expect(abs(want - ParamMigration.convertFilterFreqAmount(0.2, base: 1000)) > 0.05)  // the saved cutoff matters
        try #require(b.lfos[0].bindings.count == 2)
        #expect(abs(b.lfos[0].bindings[0].amount - want) < 1e-12)
        #expect(b.lfos[0].bindings[1].amount == 0.2)          // RES is not converted

        // Re-saved by this build: carries the marker and does not convert again.
        try SessionPersistence.save(patternView: b.patternView, engine: b, to: dir)
        let resaved = try SessionPersistence.loadPreset(from: dir)
        #expect(resaved.filterCurve == 2)
        let c = SequencerEngine()
        SessionPersistence.applyLoaded(resaved, to: c, limiterCeiling: nil)
        try #require(c.lfos[0].bindings.count == 2)
        #expect(abs(c.lfos[0].bindings[0].amount - want) < 1e-12)
        #expect(c.lfos[0].bindings[1].amount == 0.2)
    }
}

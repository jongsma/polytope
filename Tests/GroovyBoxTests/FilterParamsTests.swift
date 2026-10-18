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
}

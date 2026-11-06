import Testing
import Foundation
@testable import GroovyBox

@Suite("ModTarget")
struct ModTargetTests {

    @Test("count literal matches allCases")
    func countMatches() {
        #expect(ModTarget.count == ModTarget.allCases.count)
    }

    @Test("index is the allCases position: contiguous and unique")
    func indexContiguous() {
        for (i, t) in ModTarget.allCases.enumerated() {
            #expect(t.index == i, "\(t) has index \(t.index), expected \(i)")
        }
    }

    @Test("legacy four keep raw values and indices 0...3")
    func legacyStable() {
        #expect(ModTarget.filterFreq.rawValue == "filterFreq" && ModTarget.filterFreq.index == 0)
        #expect(ModTarget.filterRes.rawValue == "filterRes" && ModTarget.filterRes.index == 1)
        #expect(ModTarget.crushRate.rawValue == "crushRate" && ModTarget.crushRate.index == 2)
        #expect(ModTarget.crushBits.rawValue == "crushBits" && ModTarget.crushBits.index == 3)
    }

    @Test("every FX / mix target has a knob in at least one type")
    func everyTargetReachable() {
        // `.synth` takes its range from the engine, never from `knob`.
        #expect(ModTarget.synth.knob() == nil)
        for t in ModTarget.allCases where t != .synth {
            var found = false
            for d in 0...5 { if t.knob(delayType: d) != nil { found = true } }
            for r in 0...6 { if t.knob(reverbType: r) != nil { found = true } }
            #expect(found, "\(t) has no knob in any type")
        }
    }

    @Test("per-type ranges match the FX panel knobs")
    func perTypeRanges() {
        #expect(ModTarget.dlTime.knob(delayType: 1) == ModKnob(10...250))
        #expect(ModTarget.dlTime.knob(delayType: 2) == ModKnob(10...1365, curve: 2))
        #expect(ModTarget.dlTime.knob(delayType: 4) == ModKnob(10...2000, curve: 2))
        #expect(ModTarget.dlTime.knob(delayType: 3) == nil)
        #expect(ModTarget.dlFeedback.knob(delayType: 3) == ModKnob(0...0.85))
        #expect(ModTarget.dlFeedback.knob(delayType: 4) == ModKnob(0...1.2))
        #expect(ModTarget.dlFeedback.knob(delayType: 5) == nil)
        #expect(ModTarget.rvSize.knob(reverbType: 1) == ModKnob(0.1...3))
        #expect(ModTarget.rvSize.knob(reverbType: 6) == nil)
        #expect(ModTarget.rvTone.knob(reverbType: 2) == ModKnob(0...1))
        #expect(ModTarget.rvTone.knob(reverbType: 6) == ModKnob(20...4000, curve: 2))
        #expect(ModTarget.gain.knob() == ModKnob(0...1.5))
    }

    @Test("every per-type range lies inside the decode clamp range")
    func rangesInsideClamp() {
        // A knob range wider than clampedToUIRanges would let modulation
        // reach values a saved file can never hold.
        var maxed = TrackFXUIState()
        var mined = TrackFXUIState()
        for path in TrackFXUIState.delayGroupDoubles + TrackFXUIState.reverbGroupDoubles
            + TrackFXUIState.fxGroupDoubles {
            maxed[keyPath: path] = 1e9
            mined[keyPath: path] = -1e9
        }
        let hi = maxed.clampedToUIRanges(), lo = mined.clampedToUIRanges()
        // Every target with an FX knob, for each type that has it, against
        // the field its knob writes (A16). rvTone reads a different field
        // per type: Spring's 0...1 rvTone, Modal's Hz rvModalTone.
        for t in ModTarget.allCases where Self.fxGroups.contains(t.group) {
            switch t.group {
            case .delay:
                for d in 0...5 { if let k = t.knob(delayType: d) {
                    guard let path = Self.fxField[t]?(d) else {
                        Issue.record("\(t) type \(d) has a knob but no field in fxField"); continue
                    }
                    #expect(k.range.lowerBound >= lo[keyPath: path] && k.range.upperBound <= hi[keyPath: path], "\(t) type \(d)")
                } }
            case .reverb:
                for r in 0...6 { if let k = t.knob(reverbType: r) {
                    guard let path = Self.fxField[t]?(r) else {
                        Issue.record("\(t) rv \(r) has a knob but no field in fxField"); continue
                    }
                    #expect(k.range.lowerBound >= lo[keyPath: path] && k.range.upperBound <= hi[keyPath: path], "\(t) rv \(r)")
                } }
            default:
                guard let k = t.knob() else { continue }
                guard let path = Self.fxField[t]?(0) else {
                    Issue.record("\(t) has a knob but no field in fxField"); continue
                }
                #expect(k.range.lowerBound >= lo[keyPath: path] && k.range.upperBound <= hi[keyPath: path], "\(t)")
            }
        }
    }

    static let fxGroups: Set<ModTarget.Group> = [.filter, .crush, .stutter, .delay, .reverb]

    /// The `TrackFXUIState` field each FX target's knob writes, by delay or
    /// reverb type (the argument; 0 for filter / crush / stutter).
    nonisolated(unsafe) static let fxField: [ModTarget: (Int) -> WritableKeyPath<TrackFXUIState, Double>] = [
        .filterFreq: { _ in \.filterFreq }, .filterRes: { _ in \.filterRes },
        .filterDrive: { _ in \.filterDrive }, .filterBass: { _ in \.filterBass },
        .crushRate: { _ in \.crushRate }, .crushBits: { _ in \.crushBits },
        .stutterLen: { _ in \.stutterLen },
        .dlMix: { _ in \.dlMix }, .dlFeedback: { _ in \.dlFeedback }, .dlTime: { _ in \.dlTime },
        .dlDivEuclid: { _ in \.dlDivEuclid }, .dlDivBBD: { _ in \.dlDivBBD },
        .dlDivPitch: { _ in \.dlDivPitch }, .dlDecay: { _ in \.dlDecay },
        .dlFilter: { _ in \.dlFilter }, .dlDrive: { _ in \.dlDrive }, .dlTone: { _ in \.dlTone },
        .dlLfoRate: { _ in \.dlLfoRate }, .dlLfoDepth: { _ in \.dlLfoDepth },
        .dlBase: { _ in \.dlBase }, .dlSpread: { _ in \.dlSpread }, .dlTilt: { _ in \.dlTilt },
        .dlShift: { _ in \.dlShift }, .dlGrain: { _ in \.dlGrain }, .dlFreq: { _ in \.dlFreq },
        .dlLoss: { _ in \.dlLoss }, .dlImpedance: { _ in \.dlImpedance },
        .rvMix: { _ in \.rvMix }, .rvDecay: { _ in \.rvDecay }, .rvSize: { _ in \.rvSize },
        .rvPredelay: { _ in \.rvPredelay }, .rvDamping: { _ in \.rvDamping },
        .rvDiffusion: { _ in \.rvDiffusion }, .rvLowCut: { _ in \.rvLowCut },
        .rvHighCut: { _ in \.rvHighCut }, .rvMod: { _ in \.rvMod },
        .rvDensity: { _ in \.rvDensity }, .rvGrain: { _ in \.rvGrain }, .rvPitch: { _ in \.rvPitch },
        .rvSpread: { _ in \.rvSpread }, .rvDrive: { _ in \.rvDrive }, .rvInharm: { _ in \.rvInharm },
        .rvTone: { $0 == 6 ? \.rvModalTone : \.rvTone },
        .rvTension: { _ in \.rvTension }, .rvBounce: { _ in \.rvBounce },
    ]

    @Test("modulated: zero offset returns base unchanged, bit for bit")
    func zeroOffsetIdentity() {
        #expect(ModTarget.filterFreq.modulated(1234.5678, by: 0) == 1234.5678)
        #expect(ModTarget.dlTime.modulated(77.7, by: 0, delayType: 1) == 77.7)
    }

    @Test("modulated: offset moves in knob space and clamps")
    func offsetMovesAndClamps() {
        // filterRes 0.5...20 linear: base at 0.5 of travel = 10.25
        let mid = 0.5 + 0.5 * 19.5
        #expect(abs(ModTarget.filterRes.modulated(mid, by: 0.25) - (0.5 + 0.75 * 19.5)) < 1e-9)
        #expect(ModTarget.filterRes.modulated(mid, by: 4) == 20)
        #expect(ModTarget.filterRes.modulated(mid, by: -4) == 0.5)
    }

    @Test("modulated: stepped targets round")
    func steppedRounds() {
        let v = ModTarget.crushBits.modulated(8, by: 0.03)  // 8 + 0.45 -> 8
        #expect(v == v.rounded())
    }

    @Test("modulated: target without a knob for the type returns base")
    func inactiveTypeReturnsBase() {
        #expect(ModTarget.dlTime.modulated(100, by: 0.5, delayType: 3) == 100)
    }

    @Test("FREQ modulation follows the exponential knob law")
    func filterFreqExponentialMath() {
        // Equal travel per octave: +0.1 of knob travel is a fixed frequency ratio.
        let base = 1000.0, off = 0.1
        let baseNorm = log(base / 20) / log(20000.0 / 20)
        let expected = 20 * pow(20000.0 / 20, baseNorm + off)
        let got = ModTarget.filterFreq.modulated(base, by: off)
        #expect(abs(got - expected) < 1e-9 * expected)
    }

    @Test("isActive: delay time follows type and sync")
    func isActiveDelay() {
        var fx = TrackFXUIState()
        fx.delayType = 2
        #expect(ModTarget.dlTime.isActive(in: fx))
        #expect(!ModTarget.dlDivBBD.isActive(in: fx))
        fx.dlSyncBBD = true
        #expect(!ModTarget.dlTime.isActive(in: fx))
        #expect(ModTarget.dlDivBBD.isActive(in: fx))
        #expect(!ModTarget.dlDecay.isActive(in: fx))  // Euclidean only
        #expect(ModTarget.filterFreq.isActive(in: fx))  // filter always (auto-enable)
    }

    @Test("legacy binding JSON decodes")
    func legacyBindingDecodes() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":1,"kind":"crushBits"},"depth":0.4}"#
        let b = try JSONDecoder().decode(LFOBinding.self, from: Data(json.utf8))
        #expect(b.target.kind == .crushBits)
    }

    @Test("every target round-trips through LFOBinding Codable")
    func allTargetsRoundTrip() throws {
        for t in ModTarget.allCases {
            let b = LFOBinding(target: LFOTarget(trackIndex: 3, kind: t), amount: 0.7)
            let back = try JSONDecoder().decode(LFOBinding.self, from: JSONEncoder().encode(b))
            #expect(back.target == b.target)
        }
    }

    @Test("unknown target raw value drops only that binding")
    func unknownTargetDropsOnlyThatBinding() throws {
        let json = #"""
        {"enabled":true,"rateHz":1,"shape":"sine","bindings":[
          {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":0,"kind":"filterFreq"},"depth":0.5},
          {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":0,"kind":"fromTheFuture"},"depth":0.5},
          {"id":"8F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":2,"kind":"dlMix"},"depth":0.3}
        ]}
        """#
        let cfg = try JSONDecoder().decode(LFOPersistedConfig.self, from: Data(json.utf8))
        #expect(cfg.bindings.map(\.target.kind) == [.filterFreq, .dlMix])
    }

    @Test("qualifiedName disambiguates every name shared across delay types")
    func qualifiedNamesUnique() {
        let names = ModTarget.allCases.map(\.qualifiedName)
        #expect(Set(names).count == names.count)
        #expect(ModTarget.dlDivEuclid.qualifiedName == "Delay time (sync, Euclidean)")
        #expect(ModTarget.dlDivBBD.qualifiedName == "Delay time (sync, BBD)")
        #expect(ModTarget.dlDivPitch.qualifiedName == "Delay time (sync, Pitch-Shift)")
        #expect(ModTarget.dlDecay.qualifiedName == "Delay decay (Euclidean)")
        #expect(ModTarget.dlLoss.qualifiedName == "Delay decay (Waveguide)")
        #expect(ModTarget.dlMix.qualifiedName == ModTarget.dlMix.displayName)
    }

    @Test("bindingRowLabel marks targets the track's setup does not use")
    func bindingRowLabelInactive() {
        var fx = TrackFXUIState()
        fx.delayType = 2   // BBD, unsynced
        fx.dlSyncBBD = false
        #expect(ModTarget.dlMix.bindingRowLabel(in: fx) == "Delay mix")
        #expect(ModTarget.dlTime.bindingRowLabel(in: fx) == "Delay time")
        #expect(ModTarget.dlDivBBD.bindingRowLabel(in: fx) == "Delay time (sync, BBD) (inactive)")
        #expect(ModTarget.dlLoss.bindingRowLabel(in: fx) == "Delay decay (Waveguide) (inactive)")
        fx.dlSyncBBD = true
        #expect(ModTarget.dlDivBBD.bindingRowLabel(in: fx) == "Delay time (sync, BBD)")
        #expect(ModTarget.dlTime.bindingRowLabel(in: fx) == "Delay time (inactive)")
        #expect(ModTarget.filterFreq.bindingRowLabel(in: fx) == "Filter freq")
    }

    @Test("synth binding row label reads '<title> (Sound)', inactive without a slot")
    func synthRowLabel() {
        var t = LFOTarget(trackIndex: 0, kind: .synth, param: "wg_brightness")
        let fx = TrackFXUIState()
        t.synthSlot = 2
        #expect(t.rowLabel(fx: fx, paramTitle: "BRIGHTNESS") == "BRIGHTNESS (Sound)")
        t.synthSlot = -1
        #expect(t.rowLabel(fx: fx, paramTitle: "BRIGHTNESS") == "BRIGHTNESS (Sound) (inactive)")
        let fxTarget = LFOTarget(trackIndex: 0, kind: .filterFreq)
        #expect(fxTarget.rowLabel(fx: fx, paramTitle: nil) == "Filter freq")
    }

    @Test("switching a synth binding to an FX kind clears its param")
    func switchingKindClearsParam() {
        var t = LFOTarget(trackIndex: 0, kind: .synth, param: "wg_brightness")
        t.synthSlot = 2
        t.setKind(.filterFreq)
        #expect(t.kind == .filterFreq)
        #expect(t.param == nil)
        t.setKind(.synth, param: "wg_damping")
        #expect(t.kind == .synth && t.param == "wg_damping")
    }
}

import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// The FX knob table on portable math (portable libm follow-up, Task 6;
/// plan Review Focus 4): a knob at its ends, a zero offset and a stepped
/// knob give the values the libm code gave.
@Suite("FX knob table on portable math")
struct KnobTablePortableTests {

    struct Knob {
        var target: ModTarget
        var delayType: Int
        var reverbType: Int
        var lo: Double, hi: Double, curve: Double
        var stepped: Bool
        var key: String { "\(target.rawValue)/\(delayType)/\(reverbType)" }
        func modulated(_ base: Double, _ off: Double) -> Double {
            gdsp_fx_modulated_typed(Int32(target.index), Int32(delayType), Int32(reverbType), base, off)
        }
    }

    /// Every knob the C++ table holds: each target under each delay type
    /// (delay targets) or reverb type (reverb targets), the rest untyped.
    static let knobs: [Knob] = {
        var out: [Knob] = []
        for target in ModTarget.allCases {
            let types: [(Int, Int)] = switch target.group {
            case .delay: (1...5).map { ($0, 0) }
            case .reverb: (1...6).map { (0, $0) }
            default: [(0, 0)]
            }
            for (dt, rt) in types {
                var lo = 0.0, hi = 0.0, curve = 0.0
                var stepped: Int32 = 0
                guard gdsp_fx_knob_typed(Int32(target.index), Int32(dt), Int32(rt), &lo, &hi, &curve, &stepped) == 1
                else { continue }
                out.append(Knob(target: target, delayType: dt, reverbType: rt, lo: lo, hi: hi, curve: curve,
                                stepped: stepped != 0))
            }
        }
        return out
    }()

    /// The four end values of every knob as the libm code gave them
    /// (recorded from the tree before Task 6, `e2c0b71`):
    /// modulated(lo, -1) (denormalise(0)), modulated(hi, +1)
    /// (denormalise(1)), modulated(hi, -1) and modulated(lo, +1) (the
    /// normalise ends), as bit patterns.
    static let oldEnds: [String: [UInt64]] = [
        "filterFreq/0/0": [0x4034000000000000, 0x40D3880000000000, 0x4034000000000000, 0x40D3880000000000],
        "filterRes/0/0": [0x3FE0000000000000, 0x4034000000000000, 0x3FE0000000000000, 0x4034000000000000],
        "crushRate/0/0": [0x3FF0000000000000, 0x4046000000000000, 0x3FF0000000000000, 0x4046000000000000],
        "crushBits/0/0": [0x3FF0000000000000, 0x4030000000000000, 0x3FF0000000000000, 0x4030000000000000],
        "stutterLen/0/0": [0x3FF0000000000000, 0x4030000000000000, 0x3FF0000000000000, 0x4030000000000000],
        "dlMix/1/0": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "dlMix/2/0": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "dlMix/3/0": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "dlMix/4/0": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "dlMix/5/0": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "dlFeedback/1/0": [0x0, 0x3FECCCCCCCCCCCCD, 0x0, 0x3FECCCCCCCCCCCCD],
        "dlFeedback/2/0": [0x0, 0x3FECCCCCCCCCCCCD, 0x0, 0x3FECCCCCCCCCCCCD],
        "dlFeedback/3/0": [0x0, 0x3FEB333333333333, 0x0, 0x3FEB333333333333],
        "dlFeedback/4/0": [0x0, 0x3FF3333333333333, 0x0, 0x3FF3333333333333],
        "dlTime/1/0": [0x4024000000000000, 0x406F400000000000, 0x4024000000000000, 0x406F400000000000],
        "dlTime/2/0": [0x4024000000000000, 0x4095540000000000, 0x4024000000000000, 0x4095540000000000],
        "dlTime/4/0": [0x4024000000000000, 0x409F400000000000, 0x4024000000000000, 0x409F400000000000],
        "dlDivEuclid/1/0": [0x0, 0x4030000000000000, 0x0, 0x4030000000000000],
        "dlDivBBD/2/0": [0x0, 0x4030000000000000, 0x0, 0x4030000000000000],
        "dlDivPitch/4/0": [0x0, 0x4030000000000000, 0x0, 0x4030000000000000],
        "dlDecay/1/0": [0x3FD3333333333333, 0x3FF0000000000000, 0x3FD3333333333333, 0x3FF0000000000000],
        "dlFilter/1/0": [0x407F400000000000, 0x40D1940000000000, 0x407F400000000000, 0x40D1940000000000],
        "dlFilter/3/0": [0x407F400000000000, 0x40D1940000000000, 0x407F400000000000, 0x40D1940000000000],
        "dlFilter/4/0": [0x408F400000000000, 0x40D3880000000000, 0x408F400000000000, 0x40D3880000000000],
        "dlDrive/2/0": [0x3FE0000000000000, 0x4008000000000000, 0x3FE0000000000000, 0x4008000000000000],
        "dlDrive/5/0": [0x3FE0000000000000, 0x4008000000000000, 0x3FE0000000000000, 0x4008000000000000],
        "dlTone/2/0": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "dlLfoRate/2/0": [0x0, 0x4024000000000000, 0x0, 0x4024000000000000],
        "dlLfoDepth/2/0": [0x0, 0x3FE0000000000000, 0x0, 0x3FE0000000000000],
        "dlBase/3/0": [0x4024000000000000, 0x408F400000000000, 0x4024000000000000, 0x408F400000000000],
        "dlSpread/3/0": [0x0, 0x407F400000000000, 0x0, 0x407F400000000000],
        "dlTilt/3/0": [0x3FE0000000000000, 0x3FF8000000000000, 0x3FE0000000000000, 0x3FF8000000000000],
        "dlShift/4/0": [0xC038000000000000, 0x4038000000000000, 0xC038000000000000, 0x4038000000000000],
        "dlGrain/4/0": [0x4034000000000000, 0x405E000000000000, 0x4034000000000000, 0x405E000000000000],
        "dlFreq/5/0": [0x4044000000000000, 0x409F400000000000, 0x4044000000000000, 0x409F400000000000],
        "dlLoss/5/0": [0x3FE999999999999A, 0x3FEFFF2E48E8A71E, 0x3FE999999999999A, 0x3FEFFF2E48E8A71E],
        "dlImpedance/5/0": [0x3FF0000000000000, 0x4010000000000000, 0x3FF0000000000000, 0x4010000000000000],
        "rvMix/0/1": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvMix/0/2": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvMix/0/3": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvMix/0/4": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvMix/0/5": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvMix/0/6": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDecay/0/1": [0x3FB999999999999A, 0x4034000000000000, 0x3FB999999999999A, 0x4034000000000000],
        "rvDecay/0/2": [0x3FE0000000000000, 0x4020000000000000, 0x3FE0000000000000, 0x4020000000000000],
        "rvDecay/0/3": [0x3FD3333333333333, 0x4020000000000000, 0x3FD3333333333333, 0x4020000000000000],
        "rvDecay/0/4": [0x3FE0000000000000, 0x4024000000000000, 0x3FE0000000000000, 0x4024000000000000],
        "rvDecay/0/5": [0x3FD3333333333333, 0x4024000000000000, 0x3FD3333333333333, 0x4024000000000000],
        "rvDecay/0/6": [0x3FD3333333333333, 0x4024000000000000, 0x3FD3333333333333, 0x4024000000000000],
        "rvSize/0/1": [0x3FB999999999999A, 0x4008000000000000, 0x3FB999999999999A, 0x4008000000000000],
        "rvSize/0/3": [0x3FC999999999999A, 0x4000000000000000, 0x3FC999999999999A, 0x4000000000000000],
        "rvSize/0/4": [0x3FB999999999999A, 0x4010000000000000, 0x3FB999999999999A, 0x4010000000000000],
        "rvSize/0/5": [0x3FD3333333333333, 0x4000000000000000, 0x3FD3333333333333, 0x4000000000000000],
        "rvPredelay/0/1": [0x0, 0x4059000000000000, 0x0, 0x4059000000000000],
        "rvDamping/0/1": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDamping/0/2": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDamping/0/3": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDamping/0/5": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDamping/0/6": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDiffusion/0/1": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDiffusion/0/3": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDiffusion/0/5": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvLowCut/0/1": [0x4034000000000000, 0x407F400000000000, 0x4034000000000000, 0x407F400000000000],
        "rvLowCut/0/3": [0x4034000000000000, 0x407F400000000000, 0x4034000000000000, 0x407F400000000000],
        "rvLowCut/0/5": [0x4034000000000000, 0x407F400000000000, 0x4034000000000000, 0x407F400000000000],
        "rvHighCut/0/1": [0x408F400000000000, 0x40D3880000000000, 0x408F400000000000, 0x40D3880000000000],
        "rvHighCut/0/3": [0x408F400000000000, 0x40D3880000000000, 0x408F400000000000, 0x40D3880000000000],
        "rvMod/0/3": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvMod/0/5": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDensity/0/4": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvGrain/0/4": [0x4034000000000000, 0x407F400000000000, 0x4034000000000000, 0x407F400000000000],
        "rvPitch/0/4": [0xC028000000000000, 0x4028000000000000, 0xC028000000000000, 0x4028000000000000],
        "rvSpread/0/4": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvDrive/0/2": [0x3FE0000000000000, 0x4008000000000000, 0x3FE0000000000000, 0x4008000000000000],
        "rvDrive/0/6": [0x3FE0000000000000, 0x4008000000000000, 0x3FE0000000000000, 0x4008000000000000],
        "rvInharm/0/6": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvTone/0/2": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvTone/0/6": [0x4034000000000000, 0x40AF400000000000, 0x4034000000000000, 0x40AF400000000000],
        "rvTension/0/2": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "rvBounce/0/2": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "filterDrive/0/0": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
        "filterBass/0/0": [0x0, 0x3FF0000000000000, 0x0, 0x3FF0000000000000],
    ]

    @Test("ends and a zero offset give the libm values bit for bit")
    func endsAndZeroOffsetExact() {
        #expect(Self.knobs.count == 82, "\(Self.knobs.count) knobs")
        var rng = SplitMix64(seed: 0x6B_6E_6F_62)
        func unit() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        for k in Self.knobs {
            // A zero offset returns the base bit for bit (in, around and
            // far outside the range; non-finite bases too).
            var zeroMismatches = 0
            for i in 0..<1_000 {
                let base: Double = switch i {
                case 0: k.lo
                case 1: k.hi
                case 2: .nan
                case 3: .infinity
                case 4: -.infinity
                case 5: -0.0
                default: k.lo - (k.hi - k.lo) + 3 * (k.hi - k.lo) * unit()
                }
                let out = k.modulated(base, 0)
                if out.bitPattern != base.bitPattern { zeroMismatches += 1 }
                if k.target.group != .delay && k.target.group != .reverb {
                    let untyped = gdsp_fx_modulated(Int32(k.target.index), base, 0)
                    if untyped.bitPattern != base.bitPattern { zeroMismatches += 1 }
                }
            }
            #expect(zeroMismatches == 0, "\(k.key): \(zeroMismatches) zero-offset mismatches")

            let ends = [k.modulated(k.lo, -1), k.modulated(k.hi, 1), k.modulated(k.hi, -1), k.modulated(k.lo, 1)]
            let bits = ends.map(\.bitPattern)
            #expect(ends[0] == k.lo, "\(k.key): denormalise(0) \(ends[0]) is lo \(k.lo)")
            if let old = Self.oldEnds[k.key] {
                #expect(bits == old, "\(k.key): ends \(ends) moved from \(old.map { Double(bitPattern: $0) })")
            } else {
                Issue.record("\(k.key): no recorded ends")
            }
        }
        #expect(Self.oldEnds.count == Self.knobs.count, "\(Self.oldEnds.count) recorded, \(Self.knobs.count) knobs")
    }

    /// Stepped knobs round the modulated value; a last-bit change could
    /// flip a value lying on a .5 boundary. Every stepped knob is linear
    /// (curve 1: no log or pow on its path), so none can flip; the grid
    /// checks it against the Foundation model, which the libm code matched
    /// bit for bit, and lists any flip.
    @Test("stepped knobs give the same integers as before")
    func steppedUnchanged() {
        let stepped = Self.knobs.filter(\.stepped)
        #expect(stepped.count >= 8, "\(stepped.count) stepped knobs")
        var rng = SplitMix64(seed: 0x57_E9)
        func unit() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        var flips: [String] = []
        var checked = 0
        for k in stepped {
            #expect(k.curve == 1, "\(k.key): stepped knob with curve \(k.curve)")
            var bases = (0...Int(k.hi - k.lo) * 2).map { k.lo + Double($0) / 2 }   // integers and .5s
            bases += (0..<200).map { _ in k.lo + (k.hi - k.lo) * unit() }
            for base in bases {
                for o in -150...150 {
                    let off = Double(o) / 100
                    let c = k.modulated(base, off)
                    let s = k.target.modulated(base, by: off, delayType: k.delayType, reverbType: k.reverbType)
                    checked += 1
                    if c != s { flips.append("\(k.key) base \(base) off \(off): \(c) vs \(s)") }
                }
            }
        }
        print("KNOBSTEPPED \(checked) checked, \(flips.count) flips")
        #expect(flips.isEmpty, "\(flips.prefix(10))")
        #expect(checked > 100_000)
    }

    /// `Envelope.h` `knobValue` (the envelope's filter-target knob law) is
    /// `PortableKnob.denormalise` bit for bit: over the four filter laws at
    /// their real ranges and curves, and over a seeded grid of ranges and
    /// curves (0, 1 and R-3's [0.25, 4]), positions inside, at and outside
    /// [0, 1] (clamped).
    @Test("the envelope knob law is PortableKnob.denormalise bit for bit")
    func envelopeKnobValuePinned() {
        var laws: [(lo: Double, hi: Double, curve: Double)] = []
        for t in 0..<4 {
            var lo: Float = 0, hi: Float = 0, curve: Float = 0
            gdsp_debug_env_filter_knob(Int32(t), &lo, &hi, &curve)
            laws.append((Double(lo), Double(hi), Double(curve)))
        }
        var rng = SplitMix64(seed: 0xE_4B0B)
        func unit() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        for i in 0..<200 {
            let lo = 0.001 + 100 * unit()
            let hi = lo * (1 + 1999 * unit())
            let curve: Double = i % 4 == 0 ? 0 : (i % 4 == 1 ? 1 : 0.25 + 3.75 * unit())
            laws.append((lo, hi, curve))
        }
        var mismatches: [String] = []
        var checked = 0
        for law in laws {
            var norms = [0.0, 1.0, -0.25, 1.25, 0.5]
            norms += (0..<500).map { _ in unit() }
            for n in norms {
                let c = gdsp_debug_env_knob_value(n, law.lo, law.hi, law.curve)
                let p = PortableKnob.denormalise(n, lo: law.lo, hi: law.hi, curve: law.curve)
                checked += 1
                if c.bitPattern != p.bitPattern {
                    mismatches.append("lo \(law.lo) hi \(law.hi) curve \(law.curve) n \(n): \(c) vs \(p)")
                }
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.count) of \(checked): \(mismatches.prefix(5))")
        #expect(checked > 100_000)
    }

    /// R-3: every knob curve lies in [0.25, 4] (or is 0, the exponential
    /// law, or 1, linear with no pow), so `portablePowD`'s claimed range
    /// holds at the knob sites.
    @Test("knob curves lie in R-3's range")
    func curvesInRange() {
        for k in Self.knobs {
            #expect(k.curve == 0 || (k.curve >= 0.25 && k.curve <= 4), "\(k.key): curve \(k.curve)")
            if k.curve == 0 { #expect(k.hi / k.lo <= 2000, "\(k.key): hi / lo \(k.hi / k.lo)") }
        }
    }
}

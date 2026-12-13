import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// The test adapters of `Support/CppUnits.swift` render exactly what the
/// fixture helpers render (post-migration clean-up A, Tasks 8-10), so a
/// behaviour test ported onto an adapter tests the unit the fixtures pin.
@Suite("C++ unit adapters")
struct CppUnitsTests {
    typealias Signal = (l: [Float], r: [Float])

    static func input(_ frames: Int) -> Signal {
        TrackFXRender.input(frames: frames, seed: 0xADA)
    }

    /// Params at block 0, new params at block 10, an offset row from block
    /// 20 to 29, a reset at block 35.
    static func schedule<P>(_ a: P, _ b: P, mod: [ModTarget: Double])
        -> [(params: P?, mod: [ModTarget: Double], reset: Bool)] {
        (0..<40).map { k in
            (k == 0 ? a : k == 10 ? b : nil, (20..<30).contains(k) ? mod : [:], k == 35)
        }
    }

    @Test("CppDelay renders what DelayRender.renderCpp renders, every type", arguments: 1...5)
    func delayAdapterMatches(type: Int) {
        let a = ["dl_mix": 0.6, "dl_feedback": 0.55, "dl_time": 120.0, "dl_bands": 4]
        let b = ["dl_mix": 0.8, "dl_feedback": 0.7, "dl_time": 60.0, "dl_bands": 2]
        let steps = Self.schedule(a, b, mod: [.dlMix: -0.2, .dlFeedback: 0.1])
        let input = Self.input(40 * 512)
        let blocks = steps.map { s in
            DelayRender.Block(frames: 512, params: s.params.map { .some($0) } ?? .none, mod: s.mod, reset: s.reset)
        }
        let want = DelayRender.renderCpp(type: type, blocks, input: input).render
        let d = CppDelay(type: type)
        var got: Signal = ([], [])
        for (k, s) in steps.enumerated() {
            if let p = s.params { d.updateParams(p) }
            if s.reset { d.reset() }
            let table = TrackFXRender.table(s.mod)
            d.applyModulation(table.modulation(track: 0))
            var l = Array(input.l[(k * 512)..<((k + 1) * 512)]), r = Array(input.r[(k * 512)..<((k + 1) * 512)])
            d.process(left: &l, right: &r, frameCount: 512)
            withExtendedLifetime(table) {}
            got.l += l
            got.r += r
        }
        #expect(got.l.map(\.bitPattern) == want.l.map(\.bitPattern) && got.r.map(\.bitPattern) == want.r.map(\.bitPattern))
        #expect(got.l.contains { abs($0) > 0.01 })
        #expect(d.probe.type == Int32(type))
    }

    @Test("CppReverb renders what ReverbRender.renderCpp renders, every type", arguments: 1...6)
    func reverbAdapterMatches(type: Int) {
        let a = ["rv_mix": 0.5, "rv_decay": 2.0, "rv_size": 1.2]
        let b = ["rv_mix": 0.7, "rv_decay": 3.5, "rv_size": 0.8]
        let steps = Self.schedule(a, b, mod: [.rvMix: -0.2, .rvDecay: 0.1])
        let input = Self.input(40 * 512)
        let blocks = steps.map { s in
            ReverbRender.Block(frames: 512, params: s.params.map { .some($0) } ?? .none, mod: s.mod, reset: s.reset)
        }
        let want = ReverbRender.renderCpp(type: type, blocks, input: input).render
        let u = CppReverb(type: type)
        var got: Signal = ([], [])
        for (k, s) in steps.enumerated() {
            if let p = s.params { u.updateParams(p) }
            if s.reset { u.reset() }
            let table = TrackFXRender.table(s.mod)
            u.applyModulation(table.modulation(track: 0))
            var l = Array(input.l[(k * 512)..<((k + 1) * 512)]), r = Array(input.r[(k * 512)..<((k + 1) * 512)])
            u.process(left: &l, right: &r, frameCount: 512)
            withExtendedLifetime(table) {}
            got.l += l
            got.r += r
        }
        #expect(got.l.map(\.bitPattern) == want.l.map(\.bitPattern) && got.r.map(\.bitPattern) == want.r.map(\.bitPattern))
        #expect(got.l.contains { abs($0) > 0.01 })
        #expect(u.probe.type == Int32(type))
    }

    @Test("CppSendGate renders what gdsp_sendgate_* driven directly renders")
    func sendGateAdapterMatches() {
        let input = Self.input(30 * 256)
        let gate = CppSendGate(capacity: 256)
        let raw = gdsp_sendgate_create(256, 44100)!
        defer { gdsp_sendgate_destroy(raw) }
        var got: Signal = ([], []), want: Signal = ([], [])
        var moved = false
        for k in 0..<30 {
            let target: Float? = k == 3 ? 0 : k == 12 ? 1 : k == 20 ? 0 : nil
            if let target { gate.setTarget(target); gdsp_sendgate_set_target(raw, target) }
            if k == 25 { gate.settle(); gdsp_sendgate_settle(raw) }
            let range = (k * 256)..<((k + 1) * 256)
            var l = Array(input.l[range]), r = Array(input.r[range])
            var wl = l, wr = r
            // The "effect": a half-gain wet path.
            if gate.begin(left: &l, right: &r, frames: 256) {
                moved = true
                for i in 0..<256 { l[i] *= 0.5; r[i] *= 0.5 }
                gate.end(left: &l, right: &r, frames: 256)
            } else {
                for i in 0..<256 { l[i] *= 0.5; r[i] *= 0.5 }
            }
            let ran = wl.withUnsafeMutableBufferPointer { a in
                wr.withUnsafeMutableBufferPointer { b in gdsp_sendgate_begin(raw, a.baseAddress, b.baseAddress, 256) }
            }
            for i in 0..<256 { wl[i] *= 0.5; wr[i] *= 0.5 }
            if ran != 0 {
                wl.withUnsafeMutableBufferPointer { a in
                    wr.withUnsafeMutableBufferPointer { b in gdsp_sendgate_end(raw, a.baseAddress, b.baseAddress, 256) }
                }
            }
            #expect(gate.current.bitPattern == gdsp_sendgate_current(raw).bitPattern, "block \(k)")
            got.l += l; got.r += r; want.l += wl; want.r += wr
        }
        #expect(moved)
        #expect(got.l.map(\.bitPattern) == want.l.map(\.bitPattern) && got.r.map(\.bitPattern) == want.r.map(\.bitPattern))
    }

    @Test("CppMasterStage renders what MasterRender.renderCpp renders, every stage", arguments: 1...6)
    func masterStageAdapterMatches(stage: Int) {
        let type = Int32(stage)
        let a = MasterRender.descriptor(type).defaultParams
        var blocks = (0..<40).map { _ in MasterRender.Block(frames: 512) }
        blocks[0].params = a
        blocks[10].params = a.mapValues { $0 * 0.9 }
        blocks[35].reset = true
        let input = MasterRender.hot(frames: 40 * 512)
        let want = MasterRender.renderCpp(stage: type, blocks, input: input)
        let u = CppMasterStage(type: type)
        var got: Signal = ([], [])
        var gr: [Float] = []
        for (k, b) in blocks.enumerated() {
            if let p = b.params { u.updateParams(p) }
            if b.reset { u.reset() }
            var l = Array(input.l[(k * 512)..<((k + 1) * 512)]), r = Array(input.r[(k * 512)..<((k + 1) * 512)])
            u.process(left: &l, right: &r, frameCount: 512)
            got.l += l
            got.r += r
            gr.append(u.probe.gainReductionDb)
        }
        let w = want.render
        #expect(got.l.map(\.bitPattern) == w.l.map(\.bitPattern) && got.r.map(\.bitPattern) == w.r.map(\.bitPattern))
        #expect(gr.map(\.bitPattern) == want.probes.map(\.gainReductionDb.bitPattern))
        #expect(got.l.contains { abs($0) > 0.01 })
    }
}

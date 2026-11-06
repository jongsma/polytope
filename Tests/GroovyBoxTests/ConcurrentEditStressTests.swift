import Testing
import Foundation
import AVFoundation
import os
@testable import GroovyBox
import GroovyDSP

/// UI edits of every hand-off kind on one thread while another renders the
/// live callback: nothing allocates or frees on the render thread, every
/// sample stays finite, and once the edits stop the audio side plays the
/// last published value of every hand-off (plan review 10).
@Suite("Concurrent edit stress")
struct ConcurrentEditStressTests {
    static func index(_ name: String) -> Int { Const.tracks.firstIndex(of: name)! }

    /// Non-synth LFO targets (no slot resolution needed).
    static let lfoKinds: [ModTarget] = [.filterFreq, .crushRate, .stutterLen, .dlMix, .dlTime,
                                        .rvMix, .rvSize, .gain, .pan]

    @Test("UI edits of every hand-off while rendering: no allocation, finite output, the last edit of each kind plays")
    @MainActor
    func editWhileRenderStress() {
        let pattern = CleanupRenderIdentityTests.guardPattern()
        let rig = AudioThreadSafetyTests.EngineRig { pv in
            for track in pattern.tracks {
                for (step, on) in track.steps.enumerated() where on {
                    pv.setStep(track: track.name, step: step, active: true)
                }
            }
        }
        let engine = rig.engine
        HandoffIdentityTests.fxKit(engine)
        rig.render(frames: 256)                   // first block outside the count
        let tsan = ProcessInfo.processInfo.environment["GROOVY_TSAN"] == "1"

        // The edits run until the render loop has played at least
        // `minBlocks` blocks (and at least 3000 edits), so the block count
        // and the step boundaries crossed below are structural, not a
        // matter of how many renders fit in the edits' sleeps.
        let minBlocks = 150
        let rendered = OSAllocatedUnfairLock(initialState: 0)
        let done = DispatchSemaphore(value: 0)
        let ui = Thread {
            Self.runEdits(engine, count: 3000, until: { rendered.withLock { $0 } >= minBlocks })
            done.signal()
        }
        var allocs = 0
        var nonFinite = 0
        var blocks = 0
        ui.start()
        while done.wait(timeout: .now()) == .timedOut {
            gdsp_malloc_counter_begin()
            rig.render(frames: 256)
            allocs += Int(gdsp_malloc_counter_end())
            blocks += 1
            let n = blocks
            rendered.withLock { $0 = n }
            for i in 0..<256 where !rig.left[i].isFinite || !rig.right[i].isFinite { nonFinite += 1 }
        }
        if !tsan {
            #expect(allocs == 0, "\(blocks) blocks under the edit stress allocated or freed \(allocs) times")
        }
        #expect(nonFinite == 0, "\(nonFinite) non-finite samples")
        #expect(blocks >= minBlocks, "only \(blocks) blocks rendered under the edit stress")
        // The step the callback last played: the stress spanned step
        // boundaries, so pattern adoption ran under it too.
        engine.pollAudioThread()
        #expect(engine.currentStepsElapsed >= 3,
                "the stress crossed \(engine.currentStepsElapsed) step boundaries")

        // This thread is the UI thread from here on. Two steps: every
        // hand-off adopts (patterns at a step boundary, the rest per block).
        rig.render(samples: 2 * rig.stepSamples)

        let pv = engine.patternView
        #expect(AudioThreadSafetyTests.signature(engine.renderedPatternForTesting)
                == AudioThreadSafetyTests.signature(pv.pending), "the last pattern plays")

        let latest = engine.testFXControlsLatest
        let audio = engine.testTrackFXStatesAudio
        for t in 0..<audio.count {
            #expect(audio[t].controls == latest.tracks[t], "track \(t) FX controls")
        }
        #expect(engine.testMasterFXStateAudio.controls == latest.master, "master FX controls")

        for (t, d) in engine.testDelayProcessors.enumerated() {
            #expect(d.adoptedTypeForTesting == d.type, "track \(t) delay type")
            #expect(d.adoptedEffectForTesting === d.latestEffectForTesting, "track \(t) delay effect")
            #expect(d.adoptedParamsForTesting == d.latestParamsForTesting, "track \(t) delay params")
        }
        for (t, r) in engine.testReverbProcessors.enumerated() {
            #expect(r.adoptedTypeForTesting == r.type, "track \(t) reverb type")
            #expect(r.adoptedEffectForTesting === r.latestEffectForTesting, "track \(t) reverb effect")
            #expect(r.adoptedParamsForTesting == r.latestParamsForTesting, "track \(t) reverb params")
        }

        let chain = engine.masterBusChain
        let adopted = chain.adoptedConfigForTesting
        let latestChain = chain.latestConfigForTesting
        #expect(adopted.chainGen == latestChain.chainGen, "master chain generation")
        #expect(adopted.params == latestChain.params, "master params")
        #expect(adopted.effects.count == latestChain.effects.count)
        for i in 0..<min(adopted.effects.count, latestChain.effects.count) {
            #expect(adopted.effects[i] === latestChain.effects[i], "master stage \(i) instance")
            #expect(adopted.effects[i].bypass == chain.isBypassed(at: i), "master stage \(i) bypass")
        }

        for (i, lfo) in engine.lfos.enumerated() {
            let a = lfo.runtime.current.pointee
            let l = lfo.runtime.latest
            #expect(a.routes == l.routes, "LFO \(i) routes")
            #expect(a.enabled == l.enabled, "LFO \(i) enabled")
            #expect(a.rateHz == l.rateHz, "LFO \(i) rate")
            #expect(a.shape == l.shape, "LFO \(i) shape")
            #expect(l == lfo.config, "LFO \(i) latest is its observed config")
        }
    }

    /// `count` seeded UI edits, uniformly over every hand-off kind, with a
    /// short pause between them. Runs on the thread that has the UI role.
    /// At least `count` edits, then more until `until` holds.
    static func runEdits(_ engine: SequencerEngine, count: Int, until: () -> Bool = { true }) {
        var rng = SplitMix64(seed: 0x5EED)
        let pv = engine.patternView
        let tracks = Const.tracks
        func track() -> String { tracks[Int.random(in: 0..<tracks.count, using: &rng)] }
        func editFX(_ name: String, _ body: (inout TrackFXUIState) -> Void) {
            var s = pv.trackFX(name)
            body(&s)
            pv.setTrackFX(name, s)
            engine.applyTrackFX(index: index(name))
        }
        let stages = ["tape", "xform", "valve", "bus"]
        var made = 0
        while made < count || !until() {
            made += 1
            switch Int.random(in: 0..<14, using: &rng) {
            case 0:
                pv.setStep(track: track(), step: Int.random(in: 0..<16, using: &rng),
                           active: Bool.random(using: &rng))
            case 1:
                pv.setGain(track: track(), gain: Float.random(in: 0.2...1, using: &rng))
            case 2:
                let f = Double.random(in: 200...8000, using: &rng)
                let len = Double(Int.random(in: 1...8, using: &rng))
                let rate = Double(Int.random(in: 1...8, using: &rng))
                let on = Bool.random(using: &rng)
                editFX(track()) {
                    $0.filterOn = on; $0.filterFreq = f
                    $0.stutterOn = !on; $0.stutterLen = len
                    $0.crushOn = on; $0.crushRate = rate
                }
            case 3:
                let type = Double(Int.random(in: 0...5, using: &rng))
                editFX(track()) { $0.delayType = type }
            case 4:
                let type = Double(Int.random(in: 0...6, using: &rng))
                editFX(track()) { $0.reverbType = type }
            case 5:
                let bands = Double(Int.random(in: 2...4, using: &rng))
                editFX(track()) { $0.dlBands = bands }
            case 6:
                let lfo = engine.lfos[Int.random(in: 0..<engine.lfos.count, using: &rng)]
                let target = LFOTarget(trackIndex: Int.random(in: 0..<tracks.count, using: &rng),
                                       kind: lfoKinds[Int.random(in: 0..<lfoKinds.count, using: &rng)])
                let amount = Double.random(in: -1...1, using: &rng)
                switch Int.random(in: 0..<4, using: &rng) {
                case 0: lfo.bindings = [LFOBinding(target: target, amount: amount)]
                case 1:
                    if lfo.bindings.count < LFO.maxBindings {
                        lfo.bindings.append(LFOBinding(target: target, amount: amount))
                    }
                case 2: if !lfo.bindings.isEmpty { lfo.bindings.removeLast() }
                default: if !lfo.bindings.isEmpty { lfo.bindings[0].amount = amount }
                }
            case 7:
                let lfo = engine.lfos[Int.random(in: 0..<engine.lfos.count, using: &rng)]
                lfo.rateHz = Double.random(in: 0.1...12, using: &rng)
            case 8:
                let lfo = engine.lfos[Int.random(in: 0..<engine.lfos.count, using: &rng)]
                lfo.shape = LFOShape.allCases[Int.random(in: 0..<LFOShape.allCases.count, using: &rng)]
            case 9:
                let lfo = engine.lfos[Int.random(in: 0..<engine.lfos.count, using: &rng)]
                lfo.enabled.toggle()
            case 10:
                engine.setDynamicsParams([
                    "comp_threshold": Double.random(in: -30...0, using: &rng),
                    "comp_bypass": Bool.random(using: &rng) ? 1 : 0])
            case 11:
                let stage = stages[Int.random(in: 0..<stages.count, using: &rng)]
                engine.setAnalogParams(["\(stage)_bypass": Bool.random(using: &rng) ? 1 : 0,
                                        "tape_drive": Double.random(in: 0...6, using: &rng)])
            case 12:
                engine.rebuildMasterChain()
            default:
                let scope: FXBypassScope = Bool.random(using: &rng) ? .master : .track(track())
                engine.toggleFXBypass(scope)
            }
            usleep(20)
        }
    }
}

import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

// MARK: - Delay Wiring and Lifecycle Tests
//
// Red baselines recorded 2026-06-12 (before fixes):
//
//   euclidSurvivesReset  FAIL  -- reset() cleared tapOffsets + cache keys but left
//                                  steps/taps/stepMs stale; next process() found
//                                  steps==cachedSteps (both 0 after clear matched
//                                  nothing), so the tap pattern was never rebuilt.
//                                  Wet energy after reset: 0.0 forever.
//                                  Root cause: reset() set cachedSteps=0 but steps
//                                  might have been 0 too if params not set yet, OR
//                                  tapOffsets=[] with no rebuild -> process reads
//                                  zero taps -> silent wet bus.
//
//   bpmResyncReachesAllTracks  FAIL  -- only the visible FXPanel track re-synced
//                                       on BPM change (.onChange(of: patternView.bpm)
//                                       in FXPanel, line 49, is the sole observer;
//                                       tracks with dlSync* on and not in the
//                                       visible panel keep stale ms after tempo
//                                       changes).

@Suite("Delay Wiring Tests")
struct DelayWiringTests {

    // =========================================================================
    // MARK: - euclidSurvivesReset
    //
    // Sequence:
    //   1. Create Euclidean delay; call updateParams (primes tap offsets via rebuildTaps).
    //   2. Process one second of impulse -- establish wet energy > threshold.
    //   3. Call reset() -- clears buffer and rebuilds tap offsets on the call thread
    //      (UI/export thread; see reset() implementation).
    //   4. Feed another impulse; process a second of silence.
    //   5. Wet energy in the second run must be > threshold (pin: was 0.0 pre-fix).
    //
    // The red baseline: after reset(), tapOffsets was [] because reset() cleared the
    // array and set cachedSteps=0 WITHOUT calling rebuildTaps.  The first process()
    // call detected the mismatch between steps and cachedSteps only when
    // steps != cachedSteps -- but if steps happened to equal 0 (uninitialised), the
    // guard never triggered and process() looped over an empty tapOffsets, writing
    // zero wet signal forever.
    //
    // After fix: reset() calls rebuildTaps() directly so tapOffsets is populated
    // immediately on the reset call thread (UI/export), not lazily on the audio thread.
    // =========================================================================

    @Test("Euclidean delay: wet energy returns after reset() (pin: was 0.0 before fix)")
    func euclidSurvivesReset() {
        let sr = 44100
        let engine = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: sr)
        let params: [String: Double] = [
            "dl_steps": 8, "dl_taps": 3, "dl_time": 50,
            "dl_feedback": 0.4, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 0.9
        ]
        engine.updateParams(params)

        // Phase 1: process one second with an impulse at the start.
        var phase1L = [Float](repeating: 0, count: sr)
        var phase1R = [Float](repeating: 0, count: sr)
        phase1L[0] = 1.0; phase1R[0] = 1.0
        engine.process(left: &phase1L, right: &phase1R, frameCount: sr, sampleRate: sr)
        // Sanity-check: echoes arrive after ~50 ms (2205 samples).
        let energyPhase1 = phase1L[2200...].map { $0 * $0 }.reduce(0 as Float, +)
        #expect(energyPhase1 > 1e-4,
                "Phase 1 must produce wet echoes before reset (got \(energyPhase1))")

        // Phase 2: reset (clears buffers, rebuilds tapOffsets on calling thread).
        engine.reset()

        // Phase 3: feed another impulse, then silence.
        var phase2L = [Float](repeating: 0, count: sr)
        var phase2R = [Float](repeating: 0, count: sr)
        phase2L[0] = 1.0; phase2R[0] = 1.0
        engine.process(left: &phase2L, right: &phase2R, frameCount: sr, sampleRate: sr)

        // Wet energy must return after reset -- pre-fix: 0.0 forever.
        // Echo arrives at ~50 ms step offset -> sample 2205+.
        let energyPhase2 = phase2L[2200...].map { $0 * $0 }.reduce(0 as Float, +)
        #expect(energyPhase2 > 1e-4,
                "Wet energy must return after reset() (was 0.0 pre-fix; got \(energyPhase2))")

        // Also confirm no NaN/Inf in the second run.
        let hasInvalid = phase2L.contains { !$0.isFinite }
        #expect(!hasInvalid, "Phase 2 output must be fully finite after reset()")
    }

    // =========================================================================
    // MARK: - bpmResyncReachesAllTracks
    //
    // Design: the BPM observer is centralised in SequencerEngine.setBPM. All
    // production BPM write paths -- TransportToolbar TapTempo/BPMControl bindings,
    // ContentView.openPreset, and SessionPersistence.restoreOrSeed -- route through
    // engine.setBPM.  When BPM changes, the engine iterates ALL tracks whose
    // TrackFXUIState has any dlSync* flag set, recomputes delayParams(bpm:), and
    // pushes via setTrackDelay.  The former FXPanel-only observer (FXPanel.swift
    // line 49, .onChange(of: patternView.bpm)) has been REMOVED; this engine-level
    // loop is the sole BPM observer for delay sync.
    //
    // Test strategy (process-based, no UI layer):
    //
    //   1. Construct a SequencerEngine (headless, no AVAudioEngine session).
    //   2. For tracks 0 and 1 (kick, snare), configure a sync-enabled Euclidean delay
    //      (type 1, dlSyncEuclid=true) at division index 8 (1/4 note).
    //      Euclidean produces stepped taps by the Bjorklund algorithm -- first echo
    //      lands at 1*spp = stepMs ms.
    //   3. Drive each track's processor at BPM=120 to find the baseline echo.
    //   4. Reset the processor, call engine.setBPM(240) -- triggers all-track resync.
    //   5. Drive again; the echo must be at ~half the original position (time halves
    //      when BPM doubles, same 1/4 division).
    //
    // Note: the engine's delays live in its track-FX chain; the test reaches
    // them via the testDelayProcessors hook (@testable accessor, the live
    // TrackDelays) and drives each lane through engine.fxChain.process.
    // =========================================================================

    @Test("BPM resync reaches all sync-enabled tracks (not just visible FX panel track)")
    func bpmResyncReachesAllTracks() {
        let engine = SequencerEngine()
        let sr = Const.sampleRate
        let bpmStart: Double = 120.0
        let bpmNew: Double = 240.0
        let divIndex = 8  // 1/4 note: at 120 BPM -> 500 ms; at 240 BPM -> 250 ms

        let msAtStart = DelayDivision.msAt(index: divIndex, bpm: bpmStart)
        let msAtNew   = DelayDivision.msAt(index: divIndex, bpm: bpmNew)

        // Sanity-check the division math.
        #expect(abs(msAtStart - 500) < 1, "1/4 at 120 BPM should be 500 ms")
        #expect(abs(msAtNew - 250) < 1, "1/4 at 240 BPM should be 250 ms")

        let samplesAtStart = Int(msAtStart * Double(sr) / 1000)  // 22050
        let samplesAtNew   = Int(msAtNew   * Double(sr) / 1000)  // 11025

        // Helper: drive a track delay lane with an impulse; return the position of
        // the first echo (peak after sample 1000 to skip the dry transient).
        func firstEchoPos(proc: TrackDelay, bufLen: Int) -> (pos: Int, amp: Float) {
            var sigL = [Float](repeating: 0, count: bufLen)
            var sigR = [Float](repeating: 0, count: bufLen)
            sigL[0] = 1.0
            var pos = 0
            let blockSize = 512
            while pos < bufLen {
                let end = min(pos + blockSize, bufLen)
                let n = end - pos
                var blockL = Array(sigL[pos..<end])
                var blockR = Array(sigR[pos..<end])
                engine.fxChain.process(lane: proc.lane, left: &blockL, right: &blockR, count: n,
                                       stepSamples: 5512, modulation: nil, voices: nil)
                sigL.replaceSubrange(pos..<end, with: blockL)
                sigR.replaceSubrange(pos..<end, with: blockR)
                pos = end
            }
            let searchStart = 1000
            var peakPos = searchStart
            var peakAmp: Float = 0
            for i in searchStart..<bufLen {
                if abs(sigL[i]) > peakAmp {
                    peakAmp = abs(sigL[i])
                    peakPos = i
                }
            }
            return (peakPos, peakAmp)
        }

        // Configure tracks 0 and 1 with sync-enabled Euclidean delay (dlSyncEuclid=true).
        //
        // Euclidean with steps=4, taps=4: Bjorklund(4,4) = [1,1,1,1].
        // All slots active; slot 0 maps to the full-grid tap at 4*spp, slots 1-3 map
        // to 1*spp, 2*spp, 3*spp.  The FIRST echo lands at 1*spp = stepMs ms, which
        // is what the BPM-resync probe tracks.  With fb=0 and decay=1.0 each tap has
        // equal gain; wetNorm = kWetTrim/tapGainSum = 1.78/4 = 0.445 -> echo amplitude
        // ~0.45, well above the 0.01 detection floor.
        //
        // Note: previously steps=4 taps=1 was used, relying on the old i>0-skip +
        // empty-guard behaviour (E(1,4)=[1,0,0,0], skip slot 0, guard fills one tap at
        // 1*spp).  After the Task-3 slot-0 fix, E(1,4) now places the full-grid tap at
        // 4*spp (~88200 samples at 120 BPM), outside the search buffer -- no echo found.
        // Using taps=4 restores a tap at 1*spp while keeping the intent intact.
        for trackIndex in [0, 1] {
            let trackName = Const.tracks[trackIndex]
            var uiState = TrackFXUIState()
            uiState.delayType = 1           // Euclidean
            uiState.dlSyncEuclid = true
            uiState.dlDivEuclid = Double(divIndex)
            uiState.dlSteps = 4
            uiState.dlTaps = 4              // E(4,4)=[1,1,1,1]: first echo at 1*spp ms
            uiState.dlFeedback = 0.0        // fb=0: clean single echo, no recirculation
            uiState.dlDecay = 1.0
            uiState.dlFilter = 20000        // wide-open LP -- pass everything
            uiState.dlMix = 1.0

            // Store UI state (this is what PatternView/FXPanel tracks).
            engine.patternView.setTrackFX(trackName, uiState)

            // Push initial delay state at bpmStart (simulating FXPanel first push).
            let params = uiState.delayParams(bpm: bpmStart)
            engine.setTrackDelay(index: trackIndex, type: Int(uiState.delayType), params: params)
        }

        let processors = engine.testDelayProcessors

        // Phase 1: drive tracks 0 and 1 at 120 BPM; record echo positions.
        let tolerance = 2000  // +-2000 samples (~45 ms; generous for Euclidean timing variance)
        for trackIndex in [0, 1] {
            let proc = processors[trackIndex]
            // Reset: we haven't driven this processor yet, but clear any prior state.
            proc.reset()
            let bufLen = samplesAtStart + 5000
            let (posStart, ampStart) = firstEchoPos(proc: proc, bufLen: bufLen)

            #expect(ampStart > 0.01,
                    "Track \(trackIndex) at 120 BPM: impulse must produce a detectable echo (amp=\(ampStart))")

            let nearExpectedStart = abs(posStart - samplesAtStart) <= tolerance
            #expect(nearExpectedStart,
                    "Track \(trackIndex) at 120 BPM: echo at \(posStart) must be near \(samplesAtStart) (+/-\(tolerance))")
        }

        // Trigger BPM change -- the centralised observer must resync ALL tracks.
        // After this, both processors should have dl_time updated to msAtNew (~250 ms).
        engine.setBPM(bpmNew)

        // Phase 2: reset and re-drive; echo must now land at ~samplesAtNew.
        for trackIndex in [0, 1] {
            let proc = processors[trackIndex]
            proc.reset()
            let bufLen = samplesAtStart + 5000  // same buffer length; echo should be earlier
            let (posNew, ampNew) = firstEchoPos(proc: proc, bufLen: bufLen)

            #expect(ampNew > 0.01,
                    "Track \(trackIndex) at 240 BPM: impulse must produce a detectable echo (amp=\(ampNew))")

            let nearNew = abs(posNew - samplesAtNew) <= tolerance
            let nearOld = abs(posNew - samplesAtStart) <= tolerance

            // The echo must be near the NEW tempo (240 BPM = 250 ms), not the old one.
            // Pre-fix (only FXPanel track re-synced): second track kept stale 500 ms.
            #expect(nearNew,
                    "Track \(trackIndex) after setBPM(240): echo at \(posNew) must be near \(samplesAtNew) (240 BPM), not \(samplesAtStart) (120 BPM). nearNew=\(nearNew), nearOld=\(nearOld)")
        }
    }

    // =========================================================================
    // MARK: - presetLoadResyncsDelays
    //
    // Regression guard: loading a preset with a different BPM must cause
    // BPM-locked delays to be resynced.
    //
    // All production preset-load paths call engine.setBPM after loadPreset:
    //   - ContentView.openPreset   (user "Open" file picker)
    //   - SessionPersistence.restoreOrSeed  (.lastPattern and .defaultPreset)
    //
    // This test exercises the same hook directly (engine.patternView.loadPreset
    // + engine.setBPM) to verify the resync reaches a sync-enabled track.
    //
    // Strategy:
    //   1. Configure track 0 with a BPM-sync Euclidean delay at bpmStart (120).
    //   2. Confirm the echo lands near samplesAtStart (22050 for 1/4 at 120 BPM).
    //   3. Build a GroovyPreset with bpm=bpmNew (240) and call loadPreset+setBPM.
    //   4. Confirm the echo now lands near samplesAtNew (11025 for 1/4 at 240 BPM).
    //
    // Without the post-load setBPM call, the delay processor keeps its 120 BPM
    // params and the echo lands at samplesAtStart instead -- this test catches that.
    // =========================================================================

    @Test("Preset load resyncs BPM-locked delays on all sync-enabled tracks")
    func presetLoadResyncsDelays() {
        let engine = SequencerEngine()
        let sr = Const.sampleRate
        let bpmStart: Double = 120.0
        let bpmNew:   Double = 240.0
        let divIndex = 8  // 1/4 note: at 120 BPM -> 500 ms; at 240 BPM -> 250 ms

        let msAtStart = DelayDivision.msAt(index: divIndex, bpm: bpmStart)
        let msAtNew   = DelayDivision.msAt(index: divIndex, bpm: bpmNew)
        let samplesAtStart = Int(msAtStart * Double(sr) / 1000)  // 22050
        let samplesAtNew   = Int(msAtNew   * Double(sr) / 1000)  // 11025

        // E(4,4)=[1,1,1,1]: first echo at 1*spp.  See bpmResyncReachesAllTracks for
        // the full explanation of why steps=4,taps=4 is the correct probe after the
        // Task-3 slot-0 fix (the old steps=4,taps=1 relied on the now-removed i>0 skip).
        let trackName = Const.tracks[0]
        var uiState = TrackFXUIState()
        uiState.delayType    = 1          // Euclidean
        uiState.dlSyncEuclid = true
        uiState.dlDivEuclid  = Double(divIndex)
        uiState.dlSteps      = 4
        uiState.dlTaps       = 4          // E(4,4): first echo at 1*spp = stepMs ms
        uiState.dlFeedback   = 0.0        // single clean echo, no recirculation
        uiState.dlDecay      = 1.0
        uiState.dlFilter     = 20000
        uiState.dlMix        = 1.0

        engine.patternView.setTrackFX(trackName, uiState)
        let paramsStart = uiState.delayParams(bpm: bpmStart)
        engine.setTrackDelay(index: 0, type: Int(uiState.delayType), params: paramsStart)

        let proc = engine.testDelayProcessors[0]
        let tolerance = 2000  // +-2000 samples (~45 ms)

        // Helper: drive the processor with one impulse; return (peakPos, peakAmp).
        func probe(bufLen: Int) -> (pos: Int, amp: Float) {
            var sigL = [Float](repeating: 0, count: bufLen)
            var sigR = [Float](repeating: 0, count: bufLen)
            sigL[0] = 1.0
            var pos = 0
            let blockSize = 512
            while pos < bufLen {
                let end = min(pos + blockSize, bufLen)
                let n = end - pos
                var blockL = Array(sigL[pos..<end])
                var blockR = Array(sigR[pos..<end])
                engine.fxChain.process(lane: proc.lane, left: &blockL, right: &blockR, count: n,
                                       stepSamples: 5512, modulation: nil, voices: nil)
                sigL.replaceSubrange(pos..<end, with: blockL)
                sigR.replaceSubrange(pos..<end, with: blockR)
                pos = end
            }
            let searchStart = 1000
            var peakPos = searchStart
            var peakAmp: Float = 0
            for i in searchStart..<bufLen {
                if abs(sigL[i]) > peakAmp {
                    peakAmp = abs(sigL[i])
                    peakPos = i
                }
            }
            return (peakPos, peakAmp)
        }

        // Phase 1: verify echo lands at bpmStart timing.
        proc.reset()
        let bufLen = samplesAtStart + 5000
        let (posStart, ampStart) = probe(bufLen: bufLen)
        #expect(ampStart > 0.01, "Phase 1: must produce a detectable echo at 120 BPM (amp=\(ampStart))")
        #expect(abs(posStart - samplesAtStart) <= tolerance,
                "Phase 1: echo at \(posStart) must be near \(samplesAtStart) at 120 BPM")

        // Phase 2: load a preset with bpmNew, then call setBPM -- same path as
        // ContentView.openPreset.  loadPreset writes pending.bpm directly; setBPM
        // propagates the new BPM to resyncBPMLockedDelays.
        let presetTracks = engine.patternView.pending.tracks.map { track in
            TrackPreset(
                name: track.name,
                steps: track.steps,
                velocities: track.velocities,
                gain: track.gain,
                muted: track.muted,
                patternOffset: track.patternOffset,
                panSpread: track.panSpread,
                timbreDrift: track.timbreDrift,
                rhythmMode: RhythmModeCodable(from: track.rhythmMode),
                synthParams: [:],
                engineName: track.engine.name,
                // Presets now carry track FX; a preset without fx resets them.
                fx: engine.patternView.trackFX(track.name)
            )
        }
        let loadedPreset = GroovyPreset(
            bpm: bpmNew,
            groove: "Straight",
            stepCount: engine.patternView.pending.masterLength,
            bassNotes: nil,
            tracks: presetTracks
        )
        engine.patternView.loadPreset(loadedPreset)
        // setBPM: same call ContentView.openPreset makes after loadPreset.
        engine.setBPM(engine.patternView.bpm)

        // Phase 3: reset and re-drive; echo must now land at bpmNew timing.
        proc.reset()
        let (posNew, ampNew) = probe(bufLen: bufLen)
        #expect(ampNew > 0.01, "Phase 2: must produce a detectable echo at 240 BPM (amp=\(ampNew))")
        let nearNew = abs(posNew - samplesAtNew) <= tolerance
        let nearOld = abs(posNew - samplesAtStart) <= tolerance
        #expect(nearNew,
                "Phase 2: echo at \(posNew) must follow preset BPM (\(samplesAtNew) @ 240 BPM), not stale \(samplesAtStart) @ 120. nearNew=\(nearNew), nearOld=\(nearOld)")
    }

    @Test("applyAllTrackFX pushes BPM-synced delays at the loaded tempo")
    func applyAllTrackFXUsesLoadedBPM() {
        let engine = SequencerEngine()
        let sr = Const.sampleRate
        let bpmStart: Double = 120.0
        let bpmNew:   Double = 240.0
        let divIndex = 8  // 1/4 note: at 120 BPM -> 500 ms; at 240 BPM -> 250 ms

        let msAtStart = DelayDivision.msAt(index: divIndex, bpm: bpmStart)
        let msAtNew   = DelayDivision.msAt(index: divIndex, bpm: bpmNew)
        let samplesAtStart = Int(msAtStart * Double(sr) / 1000)  // 22050
        let samplesAtNew   = Int(msAtNew   * Double(sr) / 1000)  // 11025

        // E(4,4)=[1,1,1,1]: first echo at 1*spp.  See bpmResyncReachesAllTracks for
        // the full explanation of why steps=4,taps=4 is the correct probe after the
        // Task-3 slot-0 fix (the old steps=4,taps=1 relied on the now-removed i>0 skip).
        let trackName = Const.tracks[0]
        var uiState = TrackFXUIState()
        uiState.delayType    = 1          // Euclidean
        uiState.dlSyncEuclid = true
        uiState.dlDivEuclid  = Double(divIndex)
        uiState.dlSteps      = 4
        uiState.dlTaps       = 4          // E(4,4): first echo at 1*spp = stepMs ms
        uiState.dlFeedback   = 0.0        // single clean echo, no recirculation
        uiState.dlDecay      = 1.0
        uiState.dlFilter     = 20000
        uiState.dlMix        = 1.0

        engine.patternView.setTrackFX(trackName, uiState)
        let paramsStart = uiState.delayParams(bpm: bpmStart)
        engine.setTrackDelay(index: 0, type: Int(uiState.delayType), params: paramsStart)

        let proc = engine.testDelayProcessors[0]
        let tolerance = 2000  // +-2000 samples (~45 ms)

        // Helper: drive the processor with one impulse; return (peakPos, peakAmp).
        func probe(bufLen: Int) -> (pos: Int, amp: Float) {
            var sigL = [Float](repeating: 0, count: bufLen)
            var sigR = [Float](repeating: 0, count: bufLen)
            sigL[0] = 1.0
            var pos = 0
            let blockSize = 512
            while pos < bufLen {
                let end = min(pos + blockSize, bufLen)
                let n = end - pos
                var blockL = Array(sigL[pos..<end])
                var blockR = Array(sigR[pos..<end])
                engine.fxChain.process(lane: proc.lane, left: &blockL, right: &blockR, count: n,
                                       stepSamples: 5512, modulation: nil, voices: nil)
                sigL.replaceSubrange(pos..<end, with: blockL)
                sigR.replaceSubrange(pos..<end, with: blockR)
                pos = end
            }
            let searchStart = 1000
            var peakPos = searchStart
            var peakAmp: Float = 0
            for i in searchStart..<bufLen {
                if abs(sigL[i]) > peakAmp {
                    peakAmp = abs(sigL[i])
                    peakPos = i
                }
            }
            return (peakPos, peakAmp)
        }

        // Phase 1: verify echo lands at bpmStart timing.
        proc.reset()
        let bufLen = samplesAtStart + 5000
        let (posStart, ampStart) = probe(bufLen: bufLen)
        #expect(ampStart > 0.01, "Phase 1: must produce a detectable echo at 120 BPM (amp=\(ampStart))")
        #expect(abs(posStart - samplesAtStart) <= tolerance,
                "Phase 1: echo at \(posStart) must be near \(samplesAtStart) at 120 BPM")

        // Phase 2: as if a 240 BPM preset was just loaded: the UI state is in
        // place, pending.bpm changed, and the load path calls applyAllTrackFX.
        engine.patternView.setTrackFX(trackName, uiState)
        engine.patternView.bpm = bpmNew
        engine.applyAllTrackFX()

        // Phase 3: reset and re-drive; echo must now land at bpmNew timing.
        proc.reset()
        let (posNew, ampNew) = probe(bufLen: bufLen)
        #expect(ampNew > 0.01, "Phase 2: must produce a detectable echo at 240 BPM (amp=\(ampNew))")
        let nearNew = abs(posNew - samplesAtNew) <= tolerance
        let nearOld = abs(posNew - samplesAtStart) <= tolerance
        #expect(nearNew,
                "Phase 2: echo at \(posNew) must follow preset BPM (\(samplesAtNew) @ 240 BPM), not stale \(samplesAtStart) @ 120. nearNew=\(nearNew), nearOld=\(nearOld)")
    }
}

import Testing
import AppKit
import Foundation
@testable import GroovyBox

@Suite("New Session")
@MainActor
struct NewSessionTests {
    private func prefs(_ name: String) -> Preferences {
        Preferences.makeForTesting(suiteName: "NewSessionTests.\(name)")
    }

    @Test("blank lists every track, empty and Manual, with no names, colours or FX")
    func blankListsEveryTrack() {
        let p = GroovyPreset.blank(preferences: prefs("tracks"))
        #expect(p.tracks.map(\.name) == Const.tracks)
        for t in p.tracks {
            #expect(t.steps.allSatisfy { !$0 })
            #expect(t.rhythmMode.type == "manual")
            #expect(t.displayName == nil)
            #expect(t.customColor == nil)
            #expect(t.fx == TrackFXUIState())
        }
    }

    @Test("blank follows the preferences")
    func blankFollowsPreferences() {
        let pr = prefs("prefs")
        pr.defaultBPM = 97
        pr.defaultGrooveStyle = "Straight"
        pr.defaultStepCount = 32
        pr.defaultEngineByTrack = ["kick": "Waveguide"]
        pr.defaultTrackGain = 0.7
        pr.defaultPanSpread = 0.3
        pr.defaultTimbreDrift = 0.05
        let p = GroovyPreset.blank(preferences: pr)
        #expect(p.bpm == 97)
        #expect(p.groove == "Straight")
        #expect(p.stepCount == 32)
        for t in p.tracks {
            #expect(abs(t.gain - 0.7) < 0.0001)
            #expect(abs(t.panSpread - 0.3) < 0.0001)
            #expect(abs(t.timbreDrift - 0.05) < 0.0001)
        }
        let kick = p.tracks.first { $0.name == "kick" }!
        #expect(kick.engineName == "Waveguide")
        #expect(kick.synthParams == WaveguideEngine().defaultParams)
    }

    @Test("blank carries four default LFOs")
    func blankLFOsAreDefault() {
        let p = GroovyPreset.blank(preferences: prefs("lfos"))
        #expect(p.lfos?.count == 4)
        for l in p.lfos ?? [] {
            #expect(!l.enabled)
            #expect(l.rateHz == 1.0)
            #expect(l.shape == .sine)
            #expect(l.rateMode == .free)
            #expect(l.division == .quarter)
            #expect(l.phaseOffset == 0)
            #expect(l.polarity == .bipolar)
            #expect(l.bindings.isEmpty)
        }
    }

    @Test("blank carries four default (off) envelopes")
    func blankCarriesFourDefaultEnvelopes() {
        let p = GroovyPreset.blank(preferences: prefs("envelopes"))
        #expect(p.envelopes == EnvelopePersistedConfig.defaults())
        #expect(p.envelopes?.count == 4)
        for e in p.envelopes ?? [] {
            #expect(e.trigger == nil)
            #expect(e.bindings.isEmpty)
        }
    }

    @Test("New resets every envelope")
    func newSessionResetsEnvelopes() {
        let prefs = prefs("envReset")
        let e = launched(prefs)
        let bass = Const.tracks.firstIndex(of: "bass")!
        e.envelopes[2].trigger = 0
        e.envelopes[2].decayMs = 900
        e.envelopes[2].bindings = [LFOBinding(target: LFOTarget(trackIndex: bass, kind: .filterFreq))]
        e.newSession(preferences: prefs)
        #expect(e.persistedEnvelopeConfigs() == EnvelopePersistedConfig.defaults())
    }

    @Test("blank has no name and no master bus, default master FX")
    func blankHasNoNameOrMasterBus() {
        let p = GroovyPreset.blank(preferences: prefs("name"))
        #expect(p.name == nil)
        #expect(p.masterBus == nil)
        #expect(p.masterFX == TrackFXUIState())
    }

    @Test("splitting from(patternView:engine:) does not change its output")
    func fromSplitIsUnchanged() throws {
        let engine = SequencerEngine()
        engine.patternView.bpm = 133
        engine.lfos[1].enabled = true
        engine.lfos[1].rateHz = 3.5
        engine.patternView.presetName = "Dirty"
        let a = try GroovyPreset.from(patternView: engine.patternView, engine: engine).encode()
        let b = try GroovyPreset.from(
            patternView: engine.patternView,
            lfos: engine.persistedLFOConfigs(),
            envelopes: engine.persistedEnvelopeConfigs(),
            masterBus: engine.persistedMasterBus()
        ).encode()
        #expect(a == b)
    }

    private func dirtyPreset() -> GroovyPreset {
        let other = SequencerEngine()
        other.patternView.bpm = 133
        other.patternView.toggleCell(track: "kick", step: 3)
        return GroovyPreset.from(patternView: other.patternView, engine: other)
    }

    @Test("Open bumps every track's pattern revision so the editor reloads its controls")
    func openBumpsPatternRevisions() {
        let engine = SequencerEngine()
        engine.attachSetupPublisher()
        let before = Const.tracks.map { engine.rollHistory.patternRevision(track: $0) }
        engine.openLoaded(dirtyPreset(), fallbackName: "x", limiterCeiling: nil)
        for (i, t) in Const.tracks.enumerated() {
            #expect(engine.rollHistory.patternRevision(track: t) > before[i], "\(t)")
        }
    }

    @Test("Open clears undo and roll histories and applies the fallback name")
    func openClearsHistories() {
        let engine = SequencerEngine()
        engine.attachSetupPublisher()
        engine.patternView.fillMissingDefaultsFromEngines()
        engine.patternView.toggleCell(track: "kick", step: 1)
        engine.rollPattern(track: "kick", kind: .mutate)
        engine.rollSound(track: "kick", kind: .mutate)
        #expect(engine.patternHistory.canUndo)
        #expect(engine.rollHistory.canPopPattern(track: "kick", pattern: 0))
        #expect(engine.rollHistory.canPopSound(track: "kick"))
        var preset = dirtyPreset()
        preset.name = nil
        engine.patternView.presetName = nil
        engine.openLoaded(preset, fallbackName: "x", limiterCeiling: nil)
        #expect(!engine.patternHistory.canUndo)
        for t in Const.tracks {
            #expect(!engine.rollHistory.canPopPattern(track: t, pattern: 0))
            #expect(!engine.rollHistory.canPopSound(track: t))
        }
        #expect(engine.patternView.presetName == "x")
    }

    @Test("clearFXTails silences a ringing delay once the transport is stopped")
    func clearFXTailsSilencesDelay() {
        func run(clearing: Bool) -> Float {
            let rig = AudioThreadSafetyTests.EngineRig { pv in
                pv.setStep(track: "kick", step: 0, active: true)
            }
            let engine = rig.engine
            var fx = TrackFXUIState()
            fx.delayType = 2
            fx.dlMix = 1
            fx.dlFeedback = 0.9
            let idx = Const.tracks.firstIndex(of: "kick")!
            engine.setTrackDelay(index: idx, type: Int(fx.delayType),
                                 params: fx.delayParams(bpm: engine.patternView.bpm))
            rig.render(samples: 30_000)
            // Stopped: swap in an empty pattern, as New does.
            for s in 0..<engine.patternView.masterLength {
                engine.patternView.setStep(track: "kick", step: s, active: false)
            }
            if clearing { engine.clearFXTails() }
            engine.prepareTransport(limiterCeiling: nil)
            var peak: Float = 0
            var done = 0
            while done < 24_000 {
                rig.render(frames: 256)
                for i in 0..<256 { peak = max(peak, abs(rig.left[i]), abs(rig.right[i])) }
                done += 256
            }
            return peak
        }
        let ringing = run(clearing: false)
        let cleared = run(clearing: true)
        #expect(ringing > 0.001, "the echo tail must exist without the call (peak \(ringing))")
        #expect(cleared < 0.00003, "cleared render peak \(cleared) is above -90 dBFS")
    }

    // MARK: - newSession (Task 4)

    /// Every row of the spec's reset table set to a non-default value.
    static func dirty(_ engine: SequencerEngine) {
        let pv = engine.patternView
        pv.setAllLengths(24)
        for s in stride(from: 0, to: 24, by: 3) { pv.setStep(track: "kick", step: s, active: true) }
        pv.setStep(track: "snare", step: 4, active: true)
        pv.setRhythmMode(track: "hihat", mode: .euclidean(EuclideanGenerator(k: 5, n: 24)))
        engine.setBPM(150)
        engine.setGroove("Shuffle")
        engine.setEngine(track: "snare", engine: WaveguideEngine())
        var snareParams = pv.params["snare"] ?? WaveguideEngine().defaultParams
        snareParams["wg_brightness"] = 0.2
        engine.updateSynthParams(track: "snare", params: snareParams)
        pv.setGain(track: "kick", gain: 0.3)
        pv.setPan(track: "kick", pan: -0.7)
        pv.setPanSpread(track: "hihat", spread: 0.95)
        pv.setTimbreDrift(track: "clap", drift: 0.6)
        pv.setMuted(track: "clap", muted: true)
        pv.setSoloed(track: "bass", soloed: true)
        pv.setDisplayName(track: "kick", name: "Boom")
        pv.setCustomColor(track: "kick", hex: "#FF00FF")
        var fx = pv.trackFX("kick")
        fx.filterOn = true
        fx.filterFreq = 400
        fx.delayType = 2
        fx.dlMix = 0.9
        fx.dlFeedback = 0.8
        pv.setTrackFX("kick", fx)
        var master = pv.trackFX(PatternView.masterFXKey)
        master.crushOn = true
        master.crushBits = 6
        pv.setTrackFX(PatternView.masterFXKey, master)
        pv.masterFXBypassed = true
        engine.setFXBypassed(true, scope: .track("kick"))
        engine.applyAllTrackFX()
        var dyn = DynamicsUIState()
        dyn.threshold = -24; dyn.ratio = 10; dyn.ceiling = -2
        engine.setDynamicsParams(dyn.toParams())
        var ana = MasterAnalogUIState()
        ana.tapeBypass = false; ana.tapeDrive = 5
        engine.setAnalogParams(ana.toParams())
        engine.lfos[0].enabled = true
        engine.lfos[0].rateHz = 4.5
        engine.lfos[0].shape = .square
        engine.lfos[0].bindings = [
            LFOBinding(target: LFOTarget(trackIndex: 1, kind: .synth, param: "wg_brightness"), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: -0.3),
        ]
        engine.resolveSynthSlots()
        pv.presetName = "Dirty"
        engine.rollPattern(track: "kick", kind: .mutate)
        pv.toggleCell(track: "snare", step: 7)
        engine.modAssign.begin(.lfo(1))
    }

    /// A blank launch: what `GroovyBoxApp.init` does before `restoreOrSeed`
    /// with Startup = "Blank session".
    private func launched(_ prefs: Preferences) -> SequencerEngine {
        let e = SequencerEngine()
        e.applyPreferences(prefs)
        e.patternView.applyDefaults(prefs)
        return e
    }

    private func chainBypasses(_ e: SequencerEngine, ceiling: Float) -> [String] {
        e.prepareTransport(limiterCeiling: ceiling)
        return e.masterBusChain.effects.map { "\(type(of: $0)) \($0.bypass)" }
    }

    @Test("New leaves the session equal to a blank launch, field for field")
    func newEqualsBlankLaunch() throws {
        let prefs = prefs("equals")
        let a = launched(prefs)
        let b = launched(prefs)
        Self.dirty(b)
        b.newSession(preferences: prefs)

        let ja = String(decoding: try GroovyPreset.from(patternView: a.patternView, engine: a).encode(), as: UTF8.self)
        let jb = String(decoding: try GroovyPreset.from(patternView: b.patternView, engine: b).encode(), as: UTF8.self)
        #expect(ja == jb, "blank launch:\n\(ja)\nafter New:\n\(jb)")
        // The master-bus caches differ on purpose: empty at launch, the full
        // default state after New (applyMasterBus replaces them). Both read
        // as the same defaults; only `lim_ceiling` matters, and it must stay
        // uncached so the preference ceiling holds.
        #expect(a.persistedMasterBus() == b.persistedMasterBus())
        #expect(b.dynamicsParamsCache["lim_ceiling"] == nil, "no ceiling cached: the preference holds")
        #expect(b.patternView.windowTitle == "Polytope")
        #expect(b.patternView.masterFXBypassed == a.patternView.masterFXBypassed)
        #expect(b.patternView.fxBypassedTracks == a.patternView.fxBypassedTracks)
        #expect(chainBypasses(a, ceiling: prefs.safetyClipCeiling)
                == chainBypasses(b, ceiling: prefs.safetyClipCeiling))
    }

    @Test("New keeps the preferences, the monitor volume and the clipboard")
    func newKeepsPreferencesAndMonitor() {
        let prefs = prefs("keeps")
        prefs.defaultBPM = 97
        prefs.defaultStepCount = 32
        prefs.safetyClipCeiling = -1.0
        let snapshot = (prefs.defaultBPM, prefs.defaultGrooveStyle, prefs.defaultStepCount,
                        prefs.defaultMasterVolume, prefs.defaultEngineByTrack,
                        prefs.defaultTrackGain, prefs.defaultPanSpread,
                        prefs.defaultTimbreDrift, prefs.safetyClipCeiling,
                        prefs.startupMode, prefs.defaultPresetBookmark)
        let e = launched(prefs)
        e.prepareTransport(limiterCeiling: -0.3)   // a chain built with another ceiling
        Self.dirty(e)
        e.masterVolume = 0.42
        e.copyTrack("kick")
        e.newSession(preferences: prefs)

        #expect(e.patternView.bpm == 97)
        #expect(e.patternView.masterLength == 32)
        #expect(e.masterVolume == 0.42)
        #expect(e.canPaste)
        // The live limiter holds the preference ceiling (-1 dB), not the
        // dirty session's -2 dB nor the chain's -0.3 dB. The probe takes the
        // compressor out so only the limiter sets the peak.
        let compressorIndex = e.masterBusChain.effects.firstIndex { $0.kind == .compressor }!
        e.masterBusChain.edit { $0.setBypass(true, at: compressorIndex, resetOnEnable: false) }
        var left = [Float](repeating: 4, count: 8192)
        var right = left
        e.masterBusChain.process(left: &left, right: &right, frameCount: 8192, sampleRate: 44100)
        let peak = left[4096...].map { abs($0) }.max() ?? 0
        let ceiling = pow(Float(10), Float(-1) / 20)
        #expect(peak <= ceiling + 0.005, "peak \(peak) over the -1 dB ceiling")
        #expect(peak > pow(Float(10), Float(-1.5) / 20), "peak \(peak) under the -1 dB ceiling")

        #expect(prefs.defaultBPM == snapshot.0)
        #expect(prefs.defaultGrooveStyle == snapshot.1)
        #expect(prefs.defaultStepCount == snapshot.2)
        #expect(prefs.defaultMasterVolume == snapshot.3)
        #expect(prefs.defaultEngineByTrack == snapshot.4)
        #expect(prefs.defaultTrackGain == snapshot.5)
        #expect(prefs.defaultPanSpread == snapshot.6)
        #expect(prefs.defaultTimbreDrift == snapshot.7)
        #expect(prefs.safetyClipCeiling == snapshot.8)
        #expect(prefs.startupMode == snapshot.9)
        #expect(prefs.defaultPresetBookmark == snapshot.10)
    }

    @Test("New resets BYPASS, assign mode, undo, roll history and the editor revisions")
    func newResetsSessionFlags() {
        let prefs = prefs("flags")
        let e = launched(prefs)
        e.attachSetupPublisher()
        Self.dirty(e)
        #expect(e.patternView.masterFXBypassed)
        #expect(e.patternView.fxBypassedTracks.contains("kick"))
        #expect(e.modAssign.assigning == .lfo(1))
        #expect(e.patternHistory.canUndo)
        #expect(e.rollHistory.canPopPattern(track: "kick", pattern: 0))
        let before = Const.tracks.map { e.rollHistory.patternRevision(track: $0) }
        e.newSession(preferences: prefs)
        #expect(!e.patternView.masterFXBypassed)
        #expect(e.patternView.fxBypassedTracks.isEmpty)
        #expect(e.modAssign.assigning == nil)
        #expect(!e.patternHistory.canUndo)
        #expect(!e.patternHistory.canRedo)
        for (i, t) in Const.tracks.enumerated() {
            #expect(!e.rollHistory.canPopPattern(track: t, pattern: 0), "\(t)")
            #expect(!e.rollHistory.canPopSound(track: t), "\(t)")
            #expect(e.rollHistory.patternRevision(track: t) > before[i], "\(t)")
        }
    }

    @Test("New stops the transport")
    func newStopsTransport() {
        let prefs = prefs("stops")
        let e = launched(prefs)
        e.isPlaying = true
        e.currentStep = 5
        e.newSession(preferences: prefs)
        #expect(!e.isPlaying)
        #expect(e.currentStep == -1)
    }

    @Test("New publishes the blank to the callback once")
    func newPublishesOnce() {
        let prefs = prefs("once")
        let e = launched(prefs)
        Self.dirty(e)
        let before = e.patternView.handoff.publishCountForTesting
        e.newSession(preferences: prefs)
        #expect(e.patternView.handoff.publishCountForTesting == before + 1)
    }

    @Test("New publishes each track's default engine and clears every LFO")
    func newResetsEnginesAndLFOs() {
        let prefs = prefs("engines")
        let rig = AudioThreadSafetyTests.EngineRig { pv in
            pv.applyDefaults(prefs)
            pv.setStep(track: "kick", step: 0, active: true)
        }
        let e = rig.engine
        e.applyPreferences(prefs)
        let publisher = e.setupPublisher!
        Self.dirty(e)
        // Running LFO state away from LFO()'s: a free LFO, a synced one
        // (grid cycles), a sample-and-hold one.
        e.lfos[2].enabled = true
        e.lfos[2].rateMode = .sync
        e.lfos[3].enabled = true
        e.lfos[3].shape = .sampleHold
        e.lfos[3].rateHz = 7
        e.prepareTransport(limiterCeiling: nil)
        rig.render(samples: 3 * rig.stepSamples + 100)
        e.stop()
        #expect(e.lfos[3].appliedSampleHoldSeed != 0)
        #expect(e.lfos[0].phase != 0)
        #expect(e.lfos[2].lastGridCycles != nil)
        #expect(e.lfos[3].sampleHoldValue != 0)
        publisher.waitUntilIdle()
        let snare = Const.tracks.firstIndex(of: "snare")!
        #expect(e.streaming.lastSetups[snare].engine == WaveguideEngine().streamKind)
        e.newSession(preferences: prefs)
        publisher.waitUntilIdle()
        let setups = e.streaming.lastSetups
        for (i, t) in Const.tracks.enumerated() {
            let want = SynthEngines.defaultEngines[t]!
            #expect(setups[i].engine == want.streamKind, "\(t)")
            #expect(e.patternView.pending.tracks[i].engine.name == want.name, "\(t)")
        }
        let fresh = LFO()
        for (i, lfo) in e.lfos.enumerated() {
            #expect(!lfo.enabled)
            #expect(lfo.bindings.isEmpty)
            // Running state back at LFO()'s, as at a blank launch.
            #expect(lfo.phase == fresh.phase, "LFO \(i + 1) phase \(lfo.phase)")
            #expect(lfo.sampleHoldValue == fresh.sampleHoldValue, "LFO \(i + 1)")
            #expect(lfo.lastGridCycles == fresh.lastGridCycles, "LFO \(i + 1)")
            #expect(lfo.sampleHoldSeed == 0, "LFO \(i + 1) S&H seed")
            #expect(lfo.appliedSampleHoldSeed == 0, "LFO \(i + 1) applied S&H seed")
            #expect(lfo.runtime.latest.sampleHoldSeed == 0, "LFO \(i + 1) published S&H seed")
        }
    }

    // MARK: - File > New Session command

    private func enabled(ready: Bool = true, modal: Bool = false, sheet: Bool = false) -> Bool {
        FileCommands.newSessionEnabled(isReady: ready,
                                       modalSessionRunning: modal,
                                       sheetIsOpen: sheet)
    }

    @Test("New Session is disabled until ready and while a modal runs or a sheet is open")
    func newSessionEnabledGating() {
        #expect(!enabled(ready: false))
        #expect(!enabled(modal: true))
        #expect(!enabled(sheet: true))
        #expect(!enabled(ready: false, modal: true, sheet: true))
        // A text field being edited is not an input: Cmd+N stays enabled.
        #expect(enabled())
    }

    private func window<W: NSWindow>(_ type: W.Type) -> W {
        let w = W(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                  styleMask: [.titled], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        return w
    }

    @Test("a key panel (the rename popover) does not block New Session; a modal does")
    func newSessionBlocksPanelAndModal() {
        let panel = window(NSPanel.self)
        #expect(!FileCommands.newSessionBlocks(keyWindow: panel, mainWindow: nil,
                                               modalSessionRunning: false))
        #expect(!FileCommands.newSessionBlocks(keyWindow: nil, mainWindow: nil,
                                               modalSessionRunning: false))
        #expect(FileCommands.newSessionBlocks(keyWindow: panel, mainWindow: nil,
                                              modalSessionRunning: true))
    }

    @Test("a sheet on the main window blocks New Session, whichever window is key")
    func newSessionBlocksAttachedSheet() {
        let main = window(NSWindow.self)
        let other = window(NSWindow.self)
        #expect(!FileCommands.newSessionBlocks(keyWindow: other, mainWindow: main,
                                               modalSessionRunning: false))
        let sheet = window(NSWindow.self)
        // AppKit attaches a sheet only to a window on screen; park it far
        // off-screen so the test does not flash a window.
        main.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        main.orderBack(nil)
        main.beginSheet(sheet)
        defer {
            main.endSheet(sheet)
            main.orderOut(nil)
        }
        #expect(main.attachedSheet === sheet)
        // Another window is key while the Export sheet sits on the main window.
        #expect(FileCommands.newSessionBlocks(keyWindow: other, mainWindow: main,
                                              modalSessionRunning: false))
        // The sheet itself is key.
        #expect(FileCommands.newSessionBlocks(keyWindow: sheet, mainWindow: nil,
                                              modalSessionRunning: false))
    }

    @Test("the New Session alert's copy and buttons")
    func newSessionAlertCopy() {
        let generic = "This clears all 16 patterns and the song, the sounds, FX, LFOs, envelopes, mixer and master bus. "
            + "Save first to keep this session."
        #expect(NewSessionAlert.title == "Start a new session?")
        #expect(NewSessionAlert.message(presetName: nil) == generic)
        #expect(NewSessionAlert.message(presetName: "  ") == generic)
        #expect(NewSessionAlert.message(presetName: "Dub 1")
                == "This clears all 16 patterns and the song, the sounds, FX, LFOs, envelopes, mixer and master bus. "
                + "Save first to keep \"Dub 1\".")
        for text in [NewSessionAlert.title, generic, NewSessionAlert.message(presetName: "Dub 1")] {
            #expect(!text.contains("!"))
            #expect(text.unicodeScalars.allSatisfy { $0.isASCII })
        }

        let alert = NewSessionAlert.make(presetName: "Dub 1")
        #expect(alert.messageText == NewSessionAlert.title)
        #expect(alert.informativeText == NewSessionAlert.message(presetName: "Dub 1"))
        #expect(alert.alertStyle == .warning)
        #expect(alert.buttons.map(\.title) == ["Cancel", "New Session"])
        #expect(alert.buttons.first?.keyEquivalent == "\r")
        #expect(alert.buttons.last?.keyEquivalent == "")
        #expect(alert.buttons.first?.hasDestructiveAction == false)
        #expect(alert.buttons.last?.hasDestructiveAction == true)
    }
}

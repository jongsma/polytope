import Testing
import Foundation
@testable import GroovyBox

/// Velocity units, the held-step set and per-gesture velocity edits.
/// Polymeter: kick at length 12, hihat at 16.
@Suite("Velocity edits")
@MainActor
struct VelocityEditTests {

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        return engine
    }

    private func track(_ pv: PatternView, _ name: String) -> TrackState {
        pv.pending.tracks[pv.pending.trackIndex(for: name)!]
    }

    private func hits(_ steps: [Bool]) -> [Int] {
        steps.indices.filter { steps[$0] }
    }

    /// A Manual row of `length` with exactly `on` switched on.
    private func manualRow(_ pv: PatternView, _ name: String, length: Int, on: [Int]) {
        pv.setRhythmMode(track: name, mode: .manual)
        pv.setLength(Const.maxSteps, for: name)
        for i in 0..<Const.maxSteps { pv.setStep(track: name, step: i, active: false) }
        for i in on { pv.setStep(track: name, step: i, active: true) }
        pv.setLength(length, for: name)
    }

    /// Kick Manual at 12 with hits 0, 3, 7; hihat Manual at 16 with 0, 4, 8, 12.
    private func polymeter(_ engine: SequencerEngine) {
        let pv = engine.patternView
        manualRow(pv, "kick", length: 12, on: [0, 3, 7])
        manualRow(pv, "hihat", length: 16, on: [0, 4, 8, 12])
        engine.patternHistory.clear()
    }

    /// Kick Euclid 3 of 12 at offset 0; returns its last hit.
    private func euclidKick(_ engine: SequencerEngine) -> Int {
        let pv = engine.patternView
        pv.setLength(12, for: "kick")
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 12)))
        pv.setPatternOffset(track: "kick", offset: 0)
        let h = hits(Array(pv.steps(for: "kick").prefix(12))).last!
        #expect(pv.length(for: "kick") == 12)
        return h
    }

    // MARK: - Units

    @Test func unitsRoundTrip() {
        #expect(Velocity.stored(units: 127) == 1.0)
        #expect(Velocity.stored(units: 64) == Float(64) / 127)
        #expect(Velocity.stored(units: 0) == Float(1) / 127)
        #expect(Velocity.stored(units: 200) == 1.0)
        #expect(Velocity.units(1.0) == 127)
        #expect(Velocity.units(0.5) == 64)
        #expect(Velocity.units(0) == 1)
        for n in 1...127 {
            #expect(Velocity.units(Velocity.stored(units: n)) == n, "units \(n)")
        }
    }

    // MARK: - setVelocity

    @Test func setsExactlyTheRequestedSteps() {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        pv.setVelocity(track: "kick", step: 5, velocity: 0.2)
        let before = track(pv, "kick")
        let others = Const.tracks.filter { $0 != "kick" }.map { pv.trackPattern($0) }
        let mode = pv.rhythmMode(for: "kick")

        pv.setVelocity(track: "kick", steps: [3, 5, 7], units: 64, gestureKey: nil)

        let t = track(pv, "kick")
        let v = Float(64) / 127
        #expect(t.velocities[3] == v)
        #expect(t.velocities[7] == v)
        #expect(t.velocities[5] == 0.2)
        for i in 0..<Const.maxSteps where i != 3 && i != 7 {
            #expect(t.velocities[i] == before.velocities[i], "step \(i)")
        }
        #expect(Const.tracks.filter { $0 != "kick" }.map { pv.trackPattern($0) } == others)
        #expect(pv.steps(for: "kick") == before.steps)
        #expect(pv.rhythmMode(for: "kick") == mode)
    }

    @Test func pastEndIgnored() {
        let engine = makeEngine()
        let pv = engine.patternView
        manualRow(pv, "kick", length: 32, on: [0, 20])
        pv.setLength(12, for: "kick")
        engine.patternHistory.clear()
        let before = track(pv, "kick").velocities[20]
        pv.setVelocity(track: "kick", steps: [20], units: 10, gestureKey: nil)
        #expect(track(pv, "kick").velocities[20] == before)
        #expect(!engine.patternHistory.canUndo)
    }

    @Test func generatedRowStaysGenerated() {
        let engine = makeEngine()
        let pv = engine.patternView
        let h = euclidKick(engine)
        let steps = pv.steps(for: "kick")
        let mode = pv.rhythmMode(for: "kick")
        pv.setVelocity(track: "kick", steps: [h], units: 40, gestureKey: nil)
        #expect(track(pv, "kick").velocities[h] == Float(40) / 127)
        #expect(pv.rhythmMode(for: "kick") == mode)
        #expect(pv.steps(for: "kick") == steps)
    }

    @Test func reachesPublishedPattern() {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        let count = pv.handoff.publishCountForTesting
        pv.setVelocity(track: "kick", steps: [3], units: 64, gestureKey: nil)
        let kick = pv.pending.trackIndex(for: "kick")!
        #expect(pv.handoff.latestPublished.tracks[kick].velocities[3] == Float(64) / 127)
        #expect(pv.handoff.publishCountForTesting == count + 1)
    }

    @Test func gestureIsOneUndoStep() {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        let before = pv.velocities(for: "kick")
        for u in [90, 80, 70] {
            pv.setVelocity(track: "kick", steps: [3, 7], units: u, gestureKey: "stroke-velocity-A")
        }
        #expect(track(pv, "kick").velocities[3] == Float(70) / 127)
        engine.undo()
        #expect(pv.velocities(for: "kick") == before)
        #expect(!engine.patternHistory.canUndo)
        #expect(engine.patternHistory.redoName == "Edit Velocity")

        engine.redo()
        pv.setVelocity(track: "kick", steps: [3], units: 20, gestureKey: "stroke-velocity-B")
        engine.undo()
        #expect(track(pv, "kick").velocities[3] == Float(70) / 127)
        #expect(engine.patternHistory.canUndo)
        engine.undo()
        #expect(pv.velocities(for: "kick") == before)
        #expect(!engine.patternHistory.canUndo)
    }

    @Test func unchangedVelocityLeavesNoUndoStep() {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        #expect(track(pv, "kick").velocities[3] == Velocity.defaultStored)
        pv.setVelocity(track: "kick", steps: [3], units: Velocity.defaultUnits, gestureKey: nil)
        #expect(!engine.patternHistory.canUndo)
    }

    // MARK: - Held steps

    @Test func toggleHeldRules() {
        let engine = makeEngine()
        let pv = engine.patternView
        manualRow(pv, "kick", length: 32, on: [0, 3, 7, 20])
        pv.setLength(12, for: "kick")
        manualRow(pv, "hihat", length: 16, on: [0, 4, 8, 12])
        // The result says whether the step is held afterwards: only then
        // does the grid open the editor.
        #expect(!pv.toggleHeld(track: "kick", step: 5))
        #expect(pv.heldSteps == nil)
        #expect(!pv.toggleHeld(track: "kick", step: 20))
        #expect(pv.heldSteps == nil)
        #expect(pv.toggleHeld(track: "kick", step: 7))
        #expect(pv.toggleHeld(track: "kick", step: 3))
        #expect(pv.heldSteps == HeldSteps(track: "kick", steps: [3, 7]))
        #expect(!pv.toggleHeld(track: "kick", step: 3))
        #expect(pv.heldSteps == HeldSteps(track: "kick", steps: [7]))
        #expect(!pv.toggleHeld(track: "kick", step: 7))
        #expect(pv.heldSteps == nil)
        pv.toggleHeld(track: "kick", step: 3)
        pv.toggleHeld(track: "hihat", step: 12)
        #expect(pv.heldSteps == HeldSteps(track: "hihat", steps: [12]))
        pv.clearHeldSteps()
        #expect(pv.heldSteps == nil)
    }

    @Test func heldVelocityIsFirstInStepOrder() {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        pv.setVelocity(track: "kick", steps: [3], units: 90, gestureKey: nil)
        pv.setVelocity(track: "kick", steps: [7], units: 40, gestureKey: nil)
        #expect(pv.heldVelocityUnits() == nil)
        pv.toggleHeld(track: "kick", step: 7)
        pv.toggleHeld(track: "kick", step: 3)
        #expect(pv.heldVelocityUnits() == 90)
    }

    @Test func velocityEditKeepsHeld() {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        pv.toggleHeld(track: "kick", step: 3)
        pv.toggleHeld(track: "kick", step: 7)
        let held = pv.heldSteps
        pv.setVelocity(track: "kick", steps: [3, 7], units: 50, gestureKey: "stroke-velocity-A")
        #expect(pv.heldSteps == held)
        pv.setVelocity(track: "kick", step: 3, velocity: 0.2)
        #expect(pv.heldSteps == held)
        #expect(pv.heldVelocityUnits() == Velocity.units(0.2))
    }

    @Test func heldClearedByOtherEdits() {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        // Step 0 is on before and after each edit below.
        let hold = { pv.toggleHeld(track: "kick", step: 0); #expect(pv.heldSteps != nil) }

        hold()
        pv.applyFill(track: "kick", .fourOnFloor)
        #expect(pv.heldSteps == nil)

        hold()
        pv.applyBrush(track: "kick", step: 1, active: true)
        #expect(pv.heldSteps == nil)

        hold()
        pv.clearTrack("kick")
        #expect(pv.heldSteps == nil)

        pv.setStep(track: "kick", step: 0, active: true)
        hold()
        pv.setLength(10, for: "kick")
        #expect(pv.heldSteps == nil)
    }

    @Test func heldKeptByNonRowEdits() {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        pv.toggleHeld(track: "kick", step: 3)
        let held = pv.heldSteps
        pv.setChokeGroup(2, for: "kick")
        #expect(pv.heldSteps == held)
        pv.applyBrush(track: "hihat", step: 1, active: true)
        #expect(pv.steps(for: "hihat")[1])
        #expect(pv.heldSteps == held)
    }

    @Test func heldClearedByUndo() throws {
        let engine = makeEngine()
        polymeter(engine)
        let pv = engine.patternView
        pv.applyBrush(track: "kick", step: 5, active: true)
        pv.toggleHeld(track: "kick", step: 3)
        #expect(pv.heldSteps != nil)
        engine.undo()
        #expect(pv.heldSteps == nil)

        pv.toggleHeld(track: "kick", step: 3)
        #expect(pv.heldSteps != nil)
        let preset = GroovyPreset.from(patternView: pv, engine: engine)
        pv.loadPreset(preset)
        #expect(pv.heldSteps == nil)
    }

    // MARK: - Rotate / offset

    @Test func rotateMovesVelocityWithHit() {
        let engine = makeEngine()
        let pv = engine.patternView
        let h = euclidKick(engine)
        pv.setVelocity(track: "kick", steps: [h], units: 50, gestureKey: nil)
        let tail = Array(track(pv, "kick").velocities[12...])

        pv.setPatternOffset(track: "kick", offset: 1)
        let moved = (h + 1) % 12
        #expect(pv.steps(for: "kick")[moved])
        #expect(track(pv, "kick").velocities[moved] == Float(50) / 127)
        #expect(Array(track(pv, "kick").velocities[12...]) == tail)

        pv.setPatternOffset(track: "kick", offset: 0)
        #expect(track(pv, "kick").velocities[h] == Float(50) / 127)
        #expect(pv.steps(for: "kick")[h])
    }

    @Test func offsetResetsMoveVelocityBack() {
        let engine = makeEngine()
        let pv = engine.patternView
        let h = euclidKick(engine)
        pv.setVelocity(track: "kick", steps: [h], units: 50, gestureKey: nil)
        let v = Float(50) / 127

        pv.setPatternOffset(track: "kick", offset: 3)
        #expect(track(pv, "kick").velocities[(h + 3) % 12] == v)
        pv.setRhythmMode(track: "kick", mode: .manual)
        #expect(track(pv, "kick").velocities[h] == v)

        // Clamped offset: length 8 clamps offset 10 to 7, a delta of -3.
        #expect(euclidKick(engine) == h)
        pv.setPatternOffset(track: "kick", offset: 10)
        let at10 = (h + 10) % 12
        #expect(track(pv, "kick").velocities[at10] == v)
        pv.setLength(8, for: "kick")
        #expect(pv.patternOffset(for: "kick") == 7)
        let expected = ((at10 - 3) % 8 + 8) % 8
        #expect(at10 < 8)
        #expect(track(pv, "kick").velocities[expected] == v)
        #expect(track(pv, "kick").velocities[at10] == Velocity.defaultStored)
    }

    @Test func randomiseRotateBackKeepsVelocitiesOnHits() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        let hit = try #require(hits(track(pv, "kick").steps).dropFirst().first)
        let v = Velocity.stored(units: 50)
        pv.setVelocity(track: "kick", steps: [hit], units: 50, gestureKey: nil)
        let before = try #require(pv.patternSnapshot(track: "kick"))
        let velocities = track(pv, "kick").velocities

        var rng = SplitMix64(seed: 31)
        engine.rollPattern(track: "kick", kind: .randomise, using: &rng)
        let rolledOffset = pv.patternOffset(for: "kick")
        let length = pv.length(for: "kick")
        pv.setPatternOffset(track: "kick", offset: (rolledOffset + 3) % length)
        engine.stepBackPattern(track: "kick")

        #expect(pv.patternSnapshot(track: "kick") == before)
        #expect(track(pv, "kick").velocities == velocities)
        #expect(track(pv, "kick").velocities[hit] == v)
    }

    @Test func undoOfVelocityEditKeepsHeldSet() {
        let engine = makeEngine()
        let pv = engine.patternView
        manualRow(pv, "kick", length: 16, on: [3, 5])
        pv.toggleHeld(track: "kick", step: 3)
        pv.toggleHeld(track: "kick", step: 5)
        engine.patternHistory.clear()
        let held = HeldSteps(track: "kick", steps: [3, 5])
        #expect(pv.heldSteps == held)
        pv.setVelocity(track: "kick", steps: [3, 5], units: 60, gestureKey: "stroke-velocity-U")
        #expect(track(pv, "kick").velocities[3] == Velocity.stored(units: 60))
        engine.undo()
        #expect(Velocity.units(track(pv, "kick").velocities[3]) == Velocity.defaultUnits)
        #expect(Velocity.units(track(pv, "kick").velocities[5]) == Velocity.defaultUnits)
        #expect(pv.heldSteps == held)
    }

    // MARK: - Grid cell VoiceOver

    @Test func cellAccessibilityText() {
        #expect(MultiStepCell.accessibilityText(label: "KICK", step: 4, isActive: true, isHeld: true, readout: 96)
                == "KICK step 5, on, held, velocity 96")
        // Dragged, not held: the velocity without "held".
        #expect(MultiStepCell.accessibilityText(label: "KICK", step: 4, isActive: true, isHeld: false, readout: 90)
                == "KICK step 5, on, velocity 90")
        #expect(MultiStepCell.accessibilityText(label: "KICK", step: 4, isActive: true, isHeld: false, readout: nil)
                == "KICK step 5, on")
        #expect(MultiStepCell.accessibilityText(label: "KICK", step: 4, isActive: false, isHeld: false, readout: nil)
                == "KICK step 5, off")
    }

    @Test func holdActionName() {
        #expect(MultiStepCell.holdActionName == "Hold for velocity")
        #expect(MultiStepCell.offersHoldAction(isActive: true))
        #expect(!MultiStepCell.offersHoldAction(isActive: false))
    }

    // MARK: - Default velocity 100

    @Test func newStepsStartAtDefault() throws {
        let engine = makeEngine(); let pv = engine.patternView
        let d = Velocity.defaultStored
        #expect(d == Float(100) / 127)
        #expect(Velocity.defaultUnits == 100)
        // new track
        #expect(SequencerPattern().tracks.allSatisfy { $0.velocities.allSatisfy { $0 == d } })
        // click
        pv.toggleCell(track: "kick", step: 2); #expect(track(pv, "kick").velocities[2] == d)
        // brush
        pv.strokeKey = "stroke-T"; pv.applyBrush(track: "snare", step: 5, active: true); pv.strokeKey = nil
        #expect(track(pv, "snare").velocities[5] == d)
        // fill
        pv.applyFill(track: "hihat", .eighths)
        let hat = track(pv, "hihat")
        #expect(hat.steps.indices.filter { hat.steps[$0] }.allSatisfy { hat.velocities[$0] == d })
        // invert, invert onto
        pv.invertManual(track: "openhat")
        #expect(track(pv, "openhat").velocities[0] == d)
        pv.invertManual(track: "kick", onto: "clap")
        #expect(track(pv, "clap").velocities[0] == d)
        // generator on a fresh track
        pv.setRhythmMode(track: "bass", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        let bass = track(pv, "bass")
        #expect(bass.steps.contains(true))
        #expect(bass.steps.indices.filter { bass.steps[$0] }.allSatisfy { bass.velocities[$0] == d })
    }

    /// Store 40 units on `step`, then switch it off, so a path that leaves the
    /// old value behind fails.
    private func primeOff(_ pv: PatternView, _ name: String, _ step: Int) {
        pv.setStep(track: name, step: step, active: true)
        pv.setVelocity(track: name, steps: [step], units: 40, gestureKey: nil)
        pv.setStep(track: name, step: step, active: false)
        #expect(track(pv, name).velocities[step] == Velocity.stored(units: 40))
    }

    @Test func newStepOverwritesOldVelocity() {
        let engine = makeEngine(); let pv = engine.patternView
        let d = Velocity.defaultStored
        // click
        primeOff(pv, "kick", 2)
        pv.toggleCell(track: "kick", step: 2)
        #expect(track(pv, "kick").velocities[2] == d)
        // brush
        primeOff(pv, "snare", 5)
        pv.strokeKey = "stroke-T"; pv.applyBrush(track: "snare", step: 5, active: true); pv.strokeKey = nil
        #expect(track(pv, "snare").velocities[5] == d)
        // fill (.eighths switches step 0 on)
        primeOff(pv, "hihat", 0)
        pv.applyFill(track: "hihat", .eighths)
        #expect(track(pv, "hihat").velocities[0] == d)
        // invert (empty row: step 0 turns on)
        primeOff(pv, "openhat", 0)
        pv.invertManual(track: "openhat")
        #expect(track(pv, "openhat").velocities[0] == d)
        // invert onto (source kick step 7 is off, so clap step 7 turns on)
        primeOff(pv, "clap", 7)
        pv.invertManual(track: "kick", onto: "clap")
        #expect(track(pv, "clap").velocities[7] == d)
    }

    @Test func generatorKeepsEditedVelocities() throws {
        let engine = makeEngine(); let pv = engine.patternView
        pv.setRhythmMode(track: "bass", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        let hit = try #require(track(pv, "bass").steps.firstIndex(of: true))
        pv.setVelocity(track: "bass", steps: [hit], units: 50, gestureKey: nil)
        pv.setRhythmMode(track: "bass", mode: .euclidean(EuclideanGenerator(k: 5, n: 16)))
        // a generator writes no velocities: the edited value stays on its step,
        // untouched steps stay at the default
        #expect(track(pv, "bass").velocities[hit] == Velocity.stored(units: 50))
        let others = (0..<16).filter { $0 != hit }
        #expect(others.allSatisfy { track(pv, "bass").velocities[$0] == Velocity.defaultStored })
    }

    @Test func clearGivesDefault() {
        let engine = makeEngine(); let pv = engine.patternView
        manualRow(pv, "kick", length: 16, on: [3])
        pv.setVelocity(track: "kick", steps: [3], units: 40, gestureKey: nil)
        pv.clearPattern("kick")
        #expect(track(pv, "kick").velocities.allSatisfy { $0 == Velocity.defaultStored })
        manualRow(pv, "snare", length: 16, on: [4])
        pv.setVelocity(track: "snare", steps: [4], units: 40, gestureKey: nil)
        pv.clearTrack("snare")
        #expect(track(pv, "snare").velocities.allSatisfy { $0 == Velocity.defaultStored })
    }

    @Test func oldSessionKeepsStoredVelocities() throws {
        let p = try TrackLengthIdentityTests.loadedPattern(TrackLengthIdentityTests.old32())
        let snare = try #require(p.trackIndex(for: "snare"))
        #expect(p.tracks[snare].velocities[4] == 1.0)
        #expect(p.tracks[snare].velocities.prefix(32).allSatisfy { $0 == 1.0 })
        // then a click on the loaded session: only the new step is 100
        let engine = makeEngine(); let pv = engine.patternView
        pv.loadPreset(try GroovyPreset.decode(from: TrackLengthIdentityTests.old32()))
        pv.toggleCell(track: "snare", step: 5)
        #expect(track(pv, "snare").velocities[5] == Velocity.defaultStored)
        #expect(track(pv, "snare").velocities[4] == 1.0)
    }

    // MARK: - Shift-drag offset on held steps

    @Test func offsetMovesHeldStepsByOneAmount() {
        let engine = makeEngine(); let pv = engine.patternView
        manualRow(pv, "kick", length: 16, on: [3, 5])
        pv.setVelocity(track: "kick", steps: [3], units: 80, gestureKey: nil)
        pv.setVelocity(track: "kick", steps: [5], units: 110, gestureKey: nil)
        pv.toggleHeld(track: "kick", step: 3); pv.toggleHeld(track: "kick", step: 5)
        engine.patternHistory.clear()
        let start = pv.heldUnits()
        #expect(start == [3: 80, 5: 110])
        for delta in [5, 10] { pv.offsetVelocity(track: "kick", from: start, by: delta, gestureKey: "stroke-velocity-G") }
        #expect(Velocity.units(track(pv, "kick").velocities[3]) == 90)
        #expect(Velocity.units(track(pv, "kick").velocities[5]) == 120)
        pv.offsetVelocity(track: "kick", from: start, by: 30, gestureKey: "stroke-velocity-G")
        #expect(Velocity.units(track(pv, "kick").velocities[5]) == 127)
        pv.offsetVelocity(track: "kick", from: start, by: -90, gestureKey: "stroke-velocity-G")
        #expect(Velocity.units(track(pv, "kick").velocities[3]) == 1)
        #expect(Velocity.units(track(pv, "kick").velocities[5]) == 20)
        #expect(pv.heldSteps == HeldSteps(track: "kick", steps: [3, 5]))
        // back to delta 0 restores the originals within the same drag
        pv.offsetVelocity(track: "kick", from: start, by: 10, gestureKey: "stroke-velocity-G")
        pv.offsetVelocity(track: "kick", from: start, by: 0, gestureKey: "stroke-velocity-G")
        #expect(Velocity.units(track(pv, "kick").velocities[3]) == 80)
        #expect(Velocity.units(track(pv, "kick").velocities[5]) == 110)
        pv.offsetVelocity(track: "kick", from: start, by: -90, gestureKey: "stroke-velocity-G")
        let kick = pv.pending.trackIndex(for: "kick")!
        #expect(pv.handoff.latestPublished.tracks[kick].velocities[5] == Velocity.stored(units: 20))
        engine.undo()      // one drag, one undo step
        #expect(Velocity.units(track(pv, "kick").velocities[3]) == 80)
        #expect(Velocity.units(track(pv, "kick").velocities[5]) == 110)
        #expect(!engine.patternHistory.canUndo)
    }

    @Test func offsetSkipsStepsThatNoLongerPlay() {
        let engine = makeEngine(); let pv = engine.patternView
        manualRow(pv, "kick", length: 16, on: [3, 5])
        pv.setVelocity(track: "kick", steps: [3], units: 80, gestureKey: nil)
        pv.setVelocity(track: "kick", steps: [5], units: 110, gestureKey: nil)
        pv.toggleHeld(track: "kick", step: 3); pv.toggleHeld(track: "kick", step: 5)
        let start = pv.heldUnits()
        #expect(start == [3: 80, 5: 110])
        pv.setStep(track: "kick", step: 5, active: false)
        pv.offsetVelocity(track: "kick", from: start, by: 10, gestureKey: "stroke-velocity-S")
        #expect(Velocity.units(track(pv, "kick").velocities[3]) == 90)
        #expect(track(pv, "kick").velocities[5] == Velocity.stored(units: 110))
        #expect(!track(pv, "kick").steps[5])
    }

    @Test func heldUnitsEmptyWhenNothingHeld() {
        let engine = makeEngine(); let pv = engine.patternView
        pv.clearHeldSteps()
        #expect(pv.heldUnits().isEmpty)
    }
}

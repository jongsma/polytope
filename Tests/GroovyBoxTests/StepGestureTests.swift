import Testing
import Foundation
import CoreGraphics
@testable import GroovyBox

@Suite("Step gesture")
struct StepGestureTests {
    let on = StepCellInfo(brushOn: true, playsHit: true, units: 100)
    let off = StepCellInfo(brushOn: false, playsHit: false, units: 127)
    let heldOn = StepCellInfo(brushOn: true, playsHit: true, units: 80, held: true)
    let c = GridCell(row: 0, step: 3)
    let p = CGPoint(x: 50, y: 50)

    func at(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
        CGPoint(x: p.x + dx, y: p.y + dy)
    }

    static func hasBrush(_ actions: [StepGesture.Action]) -> Bool {
        actions.contains { if case .brush = $0 { true } else { false } }
    }

    /// A gesture in velocity mode on `c` (units 100), anchored at `p`.
    func inVelocity() -> StepGesture {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        _ = g.holdElapsed(time: 0.3)
        return g
    }

    @Test func pressOffPaintsAtPress() {
        var g = StepGesture()
        #expect(g.press(cell: c, info: off, at: p, time: 0, shift: false)
                == [.clearHeld, .select(c), .beginStroke, .brush(c, active: true)])
        #expect(g.release(time: 0.1) == [])
    }

    @Test func quickReleaseOnTurnsOff() {
        var g = StepGesture()
        #expect(g.press(cell: c, info: on, at: p, time: 0, shift: false) == [.clearHeld, .select(c)])
        #expect(g.release(time: 0.2) == [.beginStroke, .brush(c, active: false)])
    }

    @Test func earlyMoveBrushes() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.move(to: GridCell(row: 0, step: 5), at: at(30, 0), time: 0.1)
                == [.beginStroke, .brush(c, active: false),
                    .brush(GridCell(row: 0, step: 4), active: false),
                    .brush(GridCell(row: 0, step: 5), active: false)])
        #expect(g.release(time: 0.2) == [])
    }

    @Test func jitterInsideToleranceIsStillAClick() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.move(to: c, at: at(3, 0), time: 0.1) == [])
        #expect(g.release(time: 0.2) == [.beginStroke, .brush(c, active: false)])
    }

    @Test func stillPressEntersVelocity() {
        var g = StepGesture()
        var all = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.velocityCell == nil)
        let begin = g.holdElapsed(time: 0.3)
        #expect(begin == [.beginVelocity(c, units: 100)])
        #expect(g.velocityCell == c)
        let up = g.move(to: c, at: at(0, -10), time: 0.5)
        #expect(up == [.setVelocity(c, units: 110)])
        let down = g.move(to: c, at: at(0, 20), time: 0.6)
        #expect(down == [.setVelocity(c, units: 80)])
        let end = g.release(time: 0.7)
        #expect(end == [.endVelocity])
        #expect(g.velocityCell == nil)
        all += begin + up + down + end
        #expect(!Self.hasBrush(all))
    }

    @Test func velocityClamps() {
        var g = inVelocity()
        #expect(g.move(to: c, at: at(0, -200), time: 0.4) == [.setVelocity(c, units: 127)])
        #expect(g.move(to: c, at: at(0, 400), time: 0.5) == [.setVelocity(c, units: 1)])
        #expect(g.move(to: c, at: at(0, 500), time: 0.6) == [])
    }

    @Test func velocityDragIgnoresCells() {
        var g = inVelocity()
        #expect(g.move(to: GridCell(row: 2, step: 9), at: at(40, -5), time: 0.4)
                == [.setVelocity(c, units: 105)])
        #expect(g.move(to: nil, at: at(80, -6), time: 0.5) == [.setVelocity(c, units: 106)])
    }

    @Test func velocityAnchorsAtHoldPoint() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.move(to: c, at: at(0, 3), time: 0.1) == [])
        #expect(g.holdElapsed(time: 0.3) == [.beginVelocity(c, units: 100)])
        #expect(g.move(to: c, at: at(0, 3), time: 0.4) == [])
    }

    @Test func lateTimerMoveEntersVelocity() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        let a = g.move(to: c, at: at(0, -10), time: 0.35)
        #expect(a.first == .beginVelocity(c, units: 100))
        #expect(!Self.hasBrush(a))
        #expect(g.velocityCell == c)
        // Anchored at the late move's point: a further 5 pt up is +5.
        #expect(g.move(to: c, at: at(0, -15), time: 0.4) == [.setVelocity(c, units: 105)])
    }

    @Test func stillMoveAfterHoldEntersVelocity() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.move(to: c, at: at(0, 2), time: 0.31) == [.beginVelocity(c, units: 100)])
    }

    @Test func holdWithoutDragDoesNothing() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.release(time: 0.5) == [])
    }

    @Test func holdOnPhaseSourceWithoutHitDoesNotEnterVelocity() {
        let info = StepCellInfo(brushOn: true, playsHit: false, units: 127)
        var g = StepGesture()
        #expect(g.press(cell: c, info: info, at: p, time: 0, shift: false) == [.clearHeld, .select(c)])
        #expect(g.holdElapsed(time: 0.3) == [])
        #expect(g.velocityCell == nil)
        #expect(g.release(time: 0.2) == [.beginStroke, .brush(c, active: false)])

        // A late move past tolerance brushes rather than entering velocity.
        var h = StepGesture()
        _ = h.press(cell: c, info: info, at: p, time: 0, shift: false)
        let a = h.move(to: c, at: at(0, -10), time: 0.5)
        #expect(a == [.beginStroke, .brush(c, active: false)])
    }

    /// Carried ruling: an on step that plays no hit, held past the hold
    /// time and released without moving, toggles off like a click.
    @Test func longReleaseOnStepWithoutHitTogglesOff() {
        let info = StepCellInfo(brushOn: true, playsHit: false, units: 127)
        var g = StepGesture()
        _ = g.press(cell: c, info: info, at: p, time: 0, shift: false)
        #expect(g.holdElapsed(time: 0.3) == [])
        #expect(g.move(to: c, at: at(1, 1), time: 0.4) == [])
        #expect(g.release(time: 0.8) == [.beginStroke, .brush(c, active: false)])
    }

    /// Boundaries as the code has them: a release toggles while
    /// `time - pressTime < holdTime` (so exactly 0.3 s is a hold), and a
    /// move brushes when `distance > moveTolerance` (so exactly 4 pt is
    /// still a click).
    @Test func holdTimeBoundary() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.release(time: 0.3) == [])
        var h = StepGesture()
        _ = h.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(h.release(time: 0.299) == [.beginStroke, .brush(c, active: false)])
    }

    @Test func moveToleranceBoundary() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.move(to: c, at: at(4, 0), time: 0.1) == [])
        #expect(g.release(time: 0.2) == [.beginStroke, .brush(c, active: false)])
        var h = StepGesture()
        _ = h.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(h.move(to: c, at: at(4.01, 0), time: 0.1) == [.beginStroke, .brush(c, active: false)])
    }

    @Test func pastEndDoesNothing() {
        var g = StepGesture()
        #expect(g.press(cell: c, info: nil, at: p, time: 0, shift: false) == [.clearHeld])
        #expect(g.move(to: GridCell(row: 0, step: 6), at: at(40, 0), time: 0.1) == [])
        #expect(g.holdElapsed(time: 0.3) == [])
        #expect(g.release(time: 0.5) == [])
    }

    @Test func pressOutsideEveryCellClearsHeld() {
        var g = StepGesture()
        #expect(g.press(cell: nil, info: nil, at: p, time: 0, shift: false) == [.clearHeld])
        #expect(g.move(to: c, at: at(40, 0), time: 0.1) == [])
        #expect(g.release(time: 0.2) == [])
    }

    @Test func shiftClickTogglesHeld() {
        var g = StepGesture()
        #expect(g.press(cell: c, info: on, at: p, time: 0, shift: true) == [.select(c), .toggleHeld(c)])
        #expect(g.holdElapsed(time: 0.3) == [])
        // A Shift-drag never paints: it goes to the held-velocity drag.
        #expect(g.move(to: GridCell(row: 0, step: 8), at: at(60, -60), time: 0.4) == [.beginHeldVelocity])
        #expect(g.release(time: 0.5) == [.endVelocity])
    }

    @Test func shiftOnOffStepDoesNothing() {
        var g = StepGesture()
        #expect(g.press(cell: c, info: off, at: p, time: 0, shift: true) == [])
        #expect(g.press(cell: c, info: nil, at: p, time: 0, shift: true) == [])
    }

    @Test func cancelDropsPendingToggle() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: false)
        #expect(g.cancel() == [])
        #expect(g.release(time: 0.1) == [])

        var v = inVelocity()
        #expect(v.cancel() == [.endVelocity])
        #expect(v.velocityCell == nil)
        #expect(v.release(time: 0.5) == [])
    }

    @Test func paintStrokeExtends() {
        var g = StepGesture()
        _ = g.press(cell: c, info: off, at: p, time: 0, shift: false)
        #expect(g.move(to: GridCell(row: 0, step: 4), at: at(20, 0), time: 0.05)
                == [.brush(GridCell(row: 0, step: 4), active: true)])
        #expect(g.move(to: nil, at: at(200, 0), time: 0.06) == [])
        // A held paint stroke never enters velocity mode.
        #expect(g.holdElapsed(time: 0.5) == [])
        #expect(g.velocityCell == nil)
    }

    // MARK: - Shift-drag on held steps

    @Test func shiftDragOnHeldStepOffsetsGroup() {
        var g = StepGesture()
        #expect(g.press(cell: c, info: heldOn, at: p, time: 0, shift: true) == [.select(c)])
        #expect(g.move(to: c, at: at(0, -3), time: 0.05) == [])                // inside tolerance
        #expect(g.move(to: c, at: at(0, -5), time: 0.1) == [.beginHeldVelocity]) // engages, delta 0 here
        #expect(g.move(to: c, at: at(0, -15), time: 0.2) == [.offsetHeldVelocity(delta: 10)])
        #expect(g.move(to: GridCell(row: 0, step: 9), at: at(40, -15), time: 0.3) == []) // same delta, cells ignored
        #expect(g.move(to: c, at: at(0, 5), time: 0.4) == [.offsetHeldVelocity(delta: -10)])
        #expect(g.holdElapsed(time: 0.5) == [])
        #expect(g.release(time: 0.6) == [.endVelocity])
    }

    @Test func shiftClickOnHeldStepReleasesIt() {
        var g = StepGesture()
        _ = g.press(cell: c, info: heldOn, at: p, time: 0, shift: true)
        #expect(g.move(to: c, at: at(2, 2), time: 0.1) == [])
        #expect(g.release(time: 0.5) == [.toggleHeld(c)])
    }

    @Test func shiftDragFromUnheldStepHoldsAndOffsets() {
        // One gesture: Shift-press holds the step, the drag sets its velocity.
        var g = StepGesture()
        #expect(g.press(cell: c, info: on, at: p, time: 0, shift: true) == [.select(c), .toggleHeld(c)])
        #expect(g.move(to: c, at: at(0, -3), time: 0.05) == [])                 // inside tolerance
        #expect(g.move(to: c, at: at(0, -5), time: 0.1) == [.beginHeldVelocity])
        #expect(g.move(to: c, at: at(0, -25), time: 0.2) == [.offsetHeldVelocity(delta: 20)])
        #expect(g.release(time: 0.3) == [.endVelocity])
    }

    @Test func shiftClickOnUnheldStepStaysHeld() {
        var g = StepGesture()
        _ = g.press(cell: c, info: on, at: p, time: 0, shift: true)
        #expect(g.move(to: c, at: at(2, 2), time: 0.1) == [])
        #expect(g.release(time: 0.5) == [])   // no second toggle: it stays held
        var h = StepGesture()
        _ = h.press(cell: c, info: on, at: p, time: 0, shift: true)
        #expect(h.cancel() == [])
    }

    @Test func plainHoldOnHeldStepEditsOneStep() {
        var g = StepGesture()
        _ = g.press(cell: c, info: heldOn, at: p, time: 0, shift: false)
        #expect(g.holdElapsed(time: 0.3) == [.beginVelocity(c, units: 80)])
        #expect(g.move(to: c, at: at(0, -10), time: 0.4) == [.setVelocity(c, units: 90)])
    }

    @Test func cancelEndsGroupDrag() {
        var g = StepGesture()
        _ = g.press(cell: c, info: heldOn, at: p, time: 0, shift: true)
        _ = g.move(to: c, at: at(0, -10), time: 0.1)
        #expect(g.cancel() == [.endVelocity])
        var h = StepGesture()
        _ = h.press(cell: c, info: heldOn, at: p, time: 0, shift: true)
        #expect(h.cancel() == [])   // pending Shift-click on a held step: no toggle
    }
}

import Foundation
import CoreGraphics

/// What the grid knows about the cell under a press. nil = past the
/// track's end or outside every cell.
struct StepCellInfo: Equatable {
    /// `PatternView.brushState`: a press paints (false) or erases (true).
    var brushOn: Bool
    /// `PatternView.isStepActive`: the step plays a hit, so it can be held.
    var playsHit: Bool
    /// `Velocity.units` of the step, 1...127.
    var units: Int
    /// The step is in `PatternView.heldSteps`: a Shift-drag on it moves
    /// every held step's velocity together.
    var held: Bool = false
}

/// The pointer gesture on one grid step: click, brush stroke, hold-and-drag
/// velocity, and Shift-click to hold. Pure value type -- no UI, no pattern
/// access. The grid feeds it pointer events and the hold timer, and carries
/// out the returned actions in order.
///
/// - A press on an off step paints it on at once and starts a stroke.
/// - A press on an on step waits: a release before `holdTime` toggles it off,
///   a move beyond `moveTolerance` before `holdTime` starts an erase stroke,
///   and holding it `holdTime` (still, or moving afterwards) enters velocity
///   mode if the step plays a hit. The decision is by time, so a late hold
///   timer cannot turn a hold into a toggle. An on step that plays no hit
///   cannot be held: its release toggles it off at any press length.
/// - In velocity mode a vertical drag sets the units (up = louder), measured
///   from the pointer position where the hold engaged.
/// - Shift is read at press only. Shift-press on a step that plays a hit and
///   is not held holds it at once; a release keeps it held. Shift-press on a
///   held step waits: a release within `moveTolerance` lets it go. From
///   either press, a move beyond `moveTolerance` starts the group drag,
///   which offsets every held step's velocity (the just-held step included)
///   by one relative amount (`delta` units, up = louder, measured from where
///   the drag engaged) until release. So Shift-press-and-drag holds a step
///   and sets its velocity in one gesture.
struct StepGesture {
    static let holdTime: TimeInterval = 0.3
    static let moveTolerance: CGFloat = 4
    static let pointsPerUnit: CGFloat = 1

    enum Action: Equatable {
        case clearHeld
        case select(GridCell)                     // onCellClick(track, column)
        case beginStroke                          // fresh stroke key: one undo step
        case brush(GridCell, active: Bool)
        case beginVelocity(GridCell, units: Int)  // fresh gesture key, readout on
        case setVelocity(GridCell, units: Int)
        case endVelocity                          // readout off, key cleared
        case toggleHeld(GridCell)                 // Shift-click
        case beginHeldVelocity                    // Shift-drag on a held step: fresh key, snapshot
        case offsetHeldVelocity(delta: Int)       // relative to the snapshot; ends with .endVelocity
    }

    private struct Pending {
        let start: GridCell
        let info: StepCellInfo
        let pressPoint: CGPoint
        let pressTime: TimeInterval
        var lastPoint: CGPoint
    }

    private struct VelocityDrag {
        let cell: GridCell
        let startUnits: Int
        let anchorY: CGFloat
        var units: Int
    }

    private enum Phase {
        case idle
        case ignored
        case stroke(BrushStroke)
        case pending(Pending)
        case velocity(VelocityDrag)
        case shiftPending(cell: GridCell, pressPoint: CGPoint, releaseToggles: Bool)
        case heldVelocity(anchorY: CGFloat, delta: Int)
    }

    private var phase: Phase = .idle

    /// The step being velocity-dragged, nil otherwise.
    var velocityCell: GridCell? {
        if case .velocity(let v) = phase { return v.cell }
        return nil
    }

    mutating func press(cell: GridCell?, info: StepCellInfo?, at point: CGPoint,
                        time: TimeInterval, shift: Bool) -> [Action] {
        if shift {
            phase = .ignored
            guard let cell, let info, info.playsHit else { return [] }
            if info.held {
                phase = .shiftPending(cell: cell, pressPoint: point, releaseToggles: true)
                return [.select(cell)]
            }
            phase = .shiftPending(cell: cell, pressPoint: point, releaseToggles: false)
            return [.select(cell), .toggleHeld(cell)]
        }
        guard let cell, let info else {
            phase = .ignored
            return [.clearHeld]
        }
        if !info.brushOn {
            let stroke = BrushStroke(start: cell, startState: false)
            phase = .stroke(stroke)
            return [.clearHeld, .select(cell), .beginStroke, .brush(cell, active: stroke.value)]
        }
        phase = .pending(Pending(start: cell, info: info, pressPoint: point,
                                 pressTime: time, lastPoint: point))
        return [.clearHeld, .select(cell)]
    }

    mutating func move(to cell: GridCell?, at point: CGPoint, time: TimeInterval) -> [Action] {
        switch phase {
        case .idle, .ignored:
            return []
        case .shiftPending(_, let pressPoint, _):
            let distance = hypot(point.x - pressPoint.x, point.y - pressPoint.y)
            guard distance > Self.moveTolerance else { return [] }
            phase = .heldVelocity(anchorY: point.y, delta: 0)
            return [.beginHeldVelocity]
        case .heldVelocity(let anchorY, let last):
            let delta = Int(((anchorY - point.y) / Self.pointsPerUnit).rounded())
            guard delta != last else { return [] }
            phase = .heldVelocity(anchorY: anchorY, delta: delta)
            return [.offsetHeldVelocity(delta: delta)]
        case .pending(var pending):
            pending.lastPoint = point
            let held = Self.holds(pending, at: time)
            let distance = hypot(point.x - pending.pressPoint.x, point.y - pending.pressPoint.y)
            if held {
                return beginVelocity(pending, anchorY: point.y)
            }
            guard distance > Self.moveTolerance else {
                phase = .pending(pending)
                return []
            }
            var stroke = BrushStroke(start: pending.start, startState: true)
            var actions: [Action] = [.beginStroke, .brush(pending.start, active: stroke.value)]
            if let cell {
                actions += stroke.extend(to: cell).map { .brush($0, active: stroke.value) }
            }
            phase = .stroke(stroke)
            return actions
        case .velocity(var drag):
            let delta = Int(((drag.anchorY - point.y) / Self.pointsPerUnit).rounded())
            let units = min(127, max(1, drag.startUnits + delta))
            guard units != drag.units else { return [] }
            drag.units = units
            phase = .velocity(drag)
            return [.setVelocity(drag.cell, units: units)]
        case .stroke(var stroke):
            guard let cell else { return [] }
            let reached = stroke.extend(to: cell)
            phase = .stroke(stroke)
            return reached.map { .brush($0, active: stroke.value) }
        }
    }

    mutating func holdElapsed(time: TimeInterval) -> [Action] {
        guard case .pending(let pending) = phase, Self.holds(pending, at: time) else { return [] }
        return beginVelocity(pending, anchorY: pending.lastPoint.y)
    }

    mutating func release(time: TimeInterval) -> [Action] {
        defer { phase = .idle }
        switch phase {
        case .pending(let pending):
            // A hold on a step that plays a hit was a velocity hold with no
            // drag; a step that plays no hit (a Phase source whose shifted
            // hit is elsewhere) has no velocity to edit, so its release
            // toggles it off like a click, however long the press.
            guard time - pending.pressTime < Self.holdTime || !pending.info.playsHit
            else { return [] }
            return [.beginStroke, .brush(pending.start, active: false)]
        case .velocity, .heldVelocity:
            return [.endVelocity]
        case .shiftPending(let cell, _, let releaseToggles):
            return releaseToggles ? [.toggleHeld(cell)] : []
        case .idle, .ignored, .stroke:
            return []
        }
    }

    mutating func cancel() -> [Action] {
        defer { phase = .idle }
        switch phase {
        case .velocity, .heldVelocity: return [.endVelocity]
        default: return []
        }
    }

    /// The press has been held long enough on a step that plays a hit.
    private static func holds(_ pending: Pending, at time: TimeInterval) -> Bool {
        pending.info.playsHit && time - pending.pressTime >= holdTime
    }

    private mutating func beginVelocity(_ pending: Pending, anchorY: CGFloat) -> [Action] {
        let units = pending.info.units
        phase = .velocity(VelocityDrag(cell: pending.start, startUnits: units,
                                       anchorY: anchorY, units: units))
        return [.beginVelocity(pending.start, units: units)]
    }
}

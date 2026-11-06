import CoreGraphics
import Testing
@testable import GroovyBox

/// D2: the grid cursor model shows pencil or eraser exactly as the brush acts.
@Suite("BrushCursor")
struct BrushCursorTests {
    /// kick Manual (0 and 4 on), snare Euclidean 3/16, hihat Phase (source
    /// 0 and 2 on, offset 1), clap shortened to 12 steps.
    private func fixture() -> PatternView {
        let pv = PatternView()
        pv.setRhythmMode(track: "kick", mode: .manual)
        pv.applyBrush(track: "kick", step: 0, active: true)
        pv.applyBrush(track: "kick", step: 4, active: true)
        pv.setRhythmMode(track: "snare", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        var source = [Bool](repeating: false, count: 16)
        source[0] = true
        source[2] = true
        pv.setRhythmMode(track: "hihat", mode: .phase(PhaseGenerator(source: source, offset: 1)))
        pv.setLength(12, for: "clap")
        return pv
    }

    @Test func cursorMatchesBrush() {
        let pv = fixture()
        var pencils = 0
        var hihatSourceEraser = false
        for (row, track) in Const.tracks.enumerated() {
            for step in 0..<16 {
                let info = pv.stepCellInfo(track: track, step: step)
                let cell = GridCell(row: row, step: step)
                var g = StepGesture()
                let p = g.press(cell: cell, info: info, at: .zero, time: 0, shift: false)
                let m = g.move(to: cell, at: CGPoint(x: 0, y: 10), time: 0.05)
                let paints = (p + m).contains { if case .brush(_, true) = $0 { true } else { false } }
                let erases = (p + m).contains { if case .brush(_, false) = $0 { true } else { false } }
                let cursor = BrushCursor.forHover(info: info, assigning: false)
                #expect(cursor == (paints ? .pencil : erases ? .eraser : .none), "\(track) \(step)")
                #expect(!(paints && erases), "\(track) \(step)")
                if cursor == .pencil { pencils += 1 }
                if track == "hihat", step == 0 || step == 2, cursor == .eraser { hihatSourceEraser = true }
                if track == "clap", step >= 12 { #expect(cursor == .none, "clap \(step)") }
            }
        }
        #expect(pencils > 0)
        #expect(hihatSourceEraser)
    }

    @Test func noCursorWhileAssigning() {
        #expect(BrushCursor.forHover(info: StepCellInfo(brushOn: false, playsHit: false, units: 100),
                                     assigning: true) == .none)
    }

    @Test func stepCellInfoMatchesGrid() {
        let pv = fixture()
        pv.setVelocity(track: "kick", step: 4, velocity: 0.5)
        let info = pv.stepCellInfo(track: "kick", step: 4)
        #expect(info?.brushOn == true)
        #expect(info?.playsHit == true)
        #expect(info?.units == Velocity.units(Float(pv.velocity(track: "kick", step: 4))))
        #expect(pv.stepCellInfo(track: "clap", step: 12) == nil)
    }
}

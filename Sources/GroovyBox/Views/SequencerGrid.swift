import AppKit
import SwiftUI

struct SequencerGrid: View {
    let patternView: PatternView
    /// Read here rather than passed in as an `Int`: `currentStep` changes on
    /// every step while playing, and reading it in the parent's body would
    /// re-render the whole ContentView (including EditorPanel, whose engine
    /// submenu AppKit dismisses when rebuilt).
    let engine: SequencerEngine
    let selectedTrack: String
    let onSelectTrack: (String) -> Void
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (String, Int) -> Void
    /// A step was added to (or taken out of) the held set: select its
    /// track and open the editor, where the VELOCITY knob lives.
    let onHoldSteps: (String) -> Void
    /// Each row shows its mixer column (`Preferences.showsMixerColumn`).
    let mixerShown: Bool
    /// A touch on a column's fader or pan.
    let onMixerTouch: (String) -> Void
    /// A click on a column's meter or background.
    let onMixerOpen: (String) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow

    /// Coordinate space the rows report their cell-area frames in and the
    /// brush gesture reads locations in.
    static let coordinateSpaceName = "SequencerGrid"

    /// The step being velocity-dragged; it shows its readout.
    struct DraggedStep: Equatable {
        var track: String
        var step: Int
    }

    @State private var cellAreaFrames: [String: CGRect] = [:]
    /// Click, brush, hold-and-drag velocity and Shift-click, as a pure
    /// model; this view feeds it events and carries out its actions.
    @State private var gesture = StepGesture()
    /// Bumped at every press and reset, so a hold timer from an earlier
    /// press does nothing.
    @State private var gestureGeneration = 0
    /// Undo key of the velocity drag in progress (one drag, one undo step).
    @State private var velocityKey: String?
    /// The step being velocity-dragged, nil otherwise.
    @State private var dragged: DraggedStep?
    /// The held steps' units at the start of a Shift-drag group offset;
    /// every offset is applied to this snapshot. nil outside that drag.
    @State private var heldDragStart: HeldDragStart?
    struct HeldDragStart: Equatable {
        var track: String
        var units: [Int: Int]
    }
    /// `startLocation` of the gesture the stroke state belongs to. A
    /// different start means a new gesture, so stale state from a
    /// cancelled one (which never calls `onEnded`) is discarded.
    @State private var strokeStart: CGPoint?
    /// The page the stroke started on; every cell of the stroke maps to
    /// it, even if the page changes during the drag.
    @State private var strokePage: GridPaging?
    /// True while a drag is live; SwiftUI resets it on both end and cancel.
    @GestureState private var dragging = false
    /// Last pointer position over the grid (grid coordinate space), nil
    /// when the pointer is outside. Drives the pencil / eraser cursor.
    @State private var hoverPoint: CGPoint?
    /// Hit picking: the cell the press started in; a release in the same
    /// cell toggles that hit (drags paint nothing).
    @State private var pickPress: GridCell?

    /// The selected steps of `trackIndex` for the envelope being picked,
    /// nil when not picking.
    private func hitPicking(trackIndex: Int) -> Set<Int>? {
        guard let env = engine.modAssign.pickingHits, engine.envelopes.indices.contains(env) else { return nil }
        let p = engine.patternView.pending.selectedPattern
        return Set(engine.envelopes[env].selectedHits.filter { $0.pattern == p && $0.track == trackIndex }
            .map(\.step))
    }

    /// True when an event from a gesture starting at `startLocation`
    /// belongs to a different gesture than the one tracked by `stored`.
    static func isNewGesture(stored: CGPoint?, startLocation: CGPoint) -> Bool {
        stored != startLocation
    }

    /// Where the brush gesture applies: not on the grid itself while an
    /// LFO assigns (the cells take no LFO, and the mixer column's assign
    /// targets below it still take their clicks); everywhere otherwise,
    /// envelope assign mode included (its trigger cells are clicked).
    static func brushMask(_ modAssign: ModulationAssignState) -> GestureMask {
        modAssign.isAssigning && !modAssign.isAssigningEnvelope ? .subviews : .all
    }

    var body: some View {
        // No playhead while the grid shows a pattern other than the
        // playing one (R10): -1 for both, so no column and no row lights.
        let currentStep = engine.displayedStep
        let stepsElapsed = engine.displayedStepsElapsed
        let masterLength = patternView.masterLength
        let paging = engine.paging.clamped(masterLength: masterLength)
        let playheadColumn = paging.column(ofStep: currentStep)
        // Read in the body so Observation re-runs it on a pattern edit,
        // undo or page change under a still pointer (plan review 4).
        let wantedCursor = brushCursor
        let tagColumn = engine.envelopeTagColumn()
        // Envelope assign mode (0.9.1 addendum 3): the grid dims itself,
        // all but the cells that fire the envelope.
        let envAssign = engine.modAssign.isAssigningEnvelope
        let triggerCells = engine.modAssign.highlightedTriggerCells(on: engine)
        VStack(spacing: 0) {
            // Page buttons and FOLLOW, only when some track is over 16.
            if GridPaging.showsPages(masterLength: masterLength) {
                pageBar(paging: paging, masterLength: masterLength)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }

            // Beat markers
            HStack(spacing: 4) {
                // The row header before the cells (`TrackRow`), less this
                // line's spacing, plus the trigger-tag column when shown.
                HStack(spacing: 0) {
                    Color.clear.frame(width: Self.headerInset - 4)
                    tagColumnInset(tagColumn)
                }
                ForEach(0..<GridPaging.pageSize, id: \.self) { column in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(column == playheadColumn
                              ? theme.accent
                              : (column % 4 == 0
                                 ? Color.primary.opacity(0.16)
                                 : Color.primary.opacity(0.08)))
                        .frame(height: 4)
                        .probeFrame(LayoutProbe.beatMarker(column))
                }
                // The mixer column's width and its row spacing, less this
                // line's spacing, so the markers stay over the cells.
                if mixerShown {
                    Color.clear.frame(
                        width: MainWindowLayout.rowSpacing + MainWindowLayout.mixerColumnWidth - 4,
                        height: 1)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
            .opacity(envAssign ? 0.35 : 1)
            .notMappable(exempt: envAssign)

            // Track rows fill remaining space equally
            ForEach(Const.tracks, id: \.self) { track in
                TrackRow(
                    track: track,
                    patternView: patternView,
                    isSelected: track == selectedTrack,
                    paging: paging,
                    playingStep: patternView.trackStep(
                        track, masterStep: currentStep, stepsElapsed: stepsElapsed),
                    onSelect: { onSelectTrack(track) },
                    cursorStep: paging.clampedColumn(cursorStep, masterLength: masterLength),
                    cursorVisible: cursorVisible,
                    onCellClick: { column in onCellClick(track, column) },
                    draggedStep: dragged?.track == track ? dragged?.step : nil,
                    onHoldSteps: { onHoldSteps(track) },
                    envelopeTag: tagColumn.tag(row: Const.tracks.firstIndex(of: track) ?? -1),
                    tagColumnWidest: tagColumn.widestLabel,
                    onOpenEnvelope: { e in
                        engine.modAssign.selected = .env(e)
                        openWindow(id: "routing")
                    },
                    hitPicking: hitPicking(trackIndex: Const.tracks.firstIndex(of: track) ?? -1),
                    pickingEnvelope: engine.modAssign.pickingHits ?? 0,
                    onToggleHit: { step in
                        guard let env = engine.modAssign.pickingHits,
                              let t = Const.tracks.firstIndex(of: track) else { return }
                        engine.toggleSelectedHit(envelope: env, track: t, step: step)
                    },
                    assignTriggers: envAssign
                        ? Set(triggerCells.filter { $0.track == Const.tracks.firstIndex(of: track) }.map(\.step))
                        : nil,
                    assignEnvelope: engine.modAssign.assigning?.index ?? 0,
                    onTriggerClick: { step in
                        guard let t = Const.tracks.firstIndex(of: track) else { return }
                        engine.modAssign.clickTriggerCell(track: t, step: step, on: engine)
                    },
                    mixerColumn: mixerShown
                        ? MixerColumn(track: track, patternView: patternView, engine: engine,
                                      onTouch: { onMixerTouch(track) },
                                      onOpen: { onMixerOpen(track) })
                        : nil
                )
                .padding(.vertical, 2)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: mixerShown)
        // A length edit that shrinks the master length pulls the page in.
        .onChange(of: masterLength) { _, _ in
            engine.selectPage(engine.paging.page)
        }
        .padding(.vertical, 4)
        .coordinateSpace(name: Self.coordinateSpaceName)
        .onPreferenceChange(CellAreaFramesKey.self) { frames in
            MainActor.assumeIsolated { cellAreaFrames = frames }
        }
        .gesture(
            DragGesture(minimumDistance: 0,
                        coordinateSpace: .named(Self.coordinateSpaceName))
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { value in gestureChanged(value) }
                .onEnded { value in
                    if engine.modAssign.isPickingHits {
                        pickRelease(at: value.location)
                    } else if engine.modAssign.isAssigningEnvelope {
                        triggerRelease(at: value.location)
                    } else {
                        perform(gesture.release(time: value.time.timeIntervalSinceReferenceDate))
                    }
                    resetGesture()
                    // No hover events arrive while the button is down:
                    // re-check the cursor at the release point.
                    hoverPoint = value.location
                    updateCursor()
                },
            including: Self.brushMask(engine.modAssign)
        )
        .onContinuousHover(coordinateSpace: .named(Self.coordinateSpaceName)) { phase in
            switch phase {
            case .active(let point):
                // Store a new point only when it hits another cell (or none),
                // so the body does not re-run on every pointer move; the
                // cursor depends on the cell alone.
                if hoverPoint == nil
                    || hitTester.cell(at: hoverPoint ?? point) != hitTester.cell(at: point) {
                    hoverPoint = point
                }
                // LFO assign mode always shows the arrow.
                if !(engine.modAssign.isAssigning && !engine.modAssign.isAssigningEnvelope) {
                    updateCursor()
                }
            case .ended:
                hoverPoint = nil
                NSCursor.arrow.set()
            }
        }
        // Not while the button is down: a stroke changes the cell under the
        // pointer (paint turns it on), and the cursor must keep the shape
        // it had at the press. `onEnded` re-checks at release.
        .onChange(of: wantedCursor) { _, _ in
            if !dragging { updateCursor() }
        }
        .onChange(of: engine.modAssign.isAssigning) { _, assigning in
            if assigning { NSCursor.arrow.set() }
        }
        .onChange(of: engine.modAssign.isPickingHits) { _, picking in
            if picking { NSCursor.arrow.set() } else { updateCursor() }
        }
        .onDisappear { NSCursor.arrow.set() }
        // A cancelled drag never calls `onEnded`; `dragging` resets anyway.
        .onChange(of: dragging) { _, isDragging in
            if !isDragging {
                perform(gesture.cancel())
                resetGesture()
            }
        }
    }

    /// What a plain press at the hover point would do.
    private var brushCursor: BrushCursor {
        BrushCursor.forHover(info: hoverPoint.flatMap { hit($0).1 },
                             assigning: engine.modAssign.isAssigning || engine.modAssign.isPickingHits)
    }

    /// Set the cursor for the hover point. Called on every hover event,
    /// not only on a change, since other views reset the cursor behind
    /// the model's back (plan review 3).
    // The cursor ignores held steps and Shift: it shows what a plain press does.
    private func updateCursor() {
        switch brushCursor {
        case .pencil: NSCursor.brushPencil.set()
        case .eraser: NSCursor.brushEraser.set()
        case .none: NSCursor.arrow.set()
        }
    }

    private func resetGesture() {
        patternView.strokeKey = nil
        gestureGeneration += 1
        velocityKey = nil
        dragged = nil
        heldDragStart = nil
        strokeStart = nil
        strokePage = nil
        pickPress = nil
        engine.holdsPage = false
    }

    /// Hit picking: a release in the press cell toggles that step in the
    /// picked envelope's selection (`toggleSelectedHit` refuses non-hits).
    private func pickRelease(at location: CGPoint) {
        guard let env = engine.modAssign.pickingHits, let press = pickPress,
              hitTester.cell(at: location) == press else { return }
        engine.toggleSelectedHit(envelope: env, track: press.row, step: absoluteStep(column: press.step))
    }

    /// Envelope assign mode: a release in the press cell on one of the
    /// envelope's trigger cells shows that track's SOUND tab
    /// (`clickTriggerCell` ignores every other cell).
    private func triggerRelease(at location: CGPoint) {
        guard let press = pickPress, hitTester.cell(at: location) == press else { return }
        engine.modAssign.clickTriggerCell(track: press.row, step: absoluteStep(column: press.step),
                                          on: engine)
    }

    private var hitTester: GridHitTester {
        GridHitTester(rows: Const.tracks.map { cellAreaFrames[$0] ?? .null },
                      steps: GridPaging.pageSize, spacing: 4)
    }

    /// The pattern step under a hit-tested column on the page the stroke
    /// started on (the visible page before a stroke).
    private func absoluteStep(column: Int) -> Int {
        (strokePage ?? engine.paging.clamped(masterLength: patternView.masterLength))
            .absoluteStep(column: column)
    }

    /// The row header's width before the cells, without the tag column:
    /// choke chip, name pill and M / S chips, each with the row spacing.
    static var headerInset: CGFloat {
        MainWindowLayout.chokeSlot + MainWindowLayout.rowSpacing
            + MainWindowLayout.namePillWidth + MainWindowLayout.rowSpacing
            + MainWindowLayout.muteSoloWidth + MainWindowLayout.rowSpacing
    }

    /// The trigger-tag column's width plus its spacing (8) in `TrackRow`,
    /// empty when no row has a tag, so the beat markers and the page bar
    /// stay in line with the cells.
    @ViewBuilder
    private func tagColumnInset(_ column: EnvelopeTagColumn) -> some View {
        if let widest = column.widestLabel {
            EnvelopeTagSlot(widestLabel: widest)
                .frame(height: 1)
                .clipped()
            Color.clear.frame(width: 8, height: 1)
        }
    }

    /// "1-16" ... pills for the pages the master length needs, then FOLLOW.
    private func pageBar(paging: GridPaging, masterLength: Int) -> some View {
        HStack(spacing: 6) {
            // Lines the first pill up with the beat markers (their inset
            // plus their spacing 4, minus this row's spacing 6).
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.headerInset - 6, height: 1)
                tagColumnInset(engine.envelopeTagColumn())
            }
            ForEach(0..<GridPaging.pageCount(masterLength: masterLength), id: \.self) { index in
                let selected = index == paging.page
                Button {
                    // A page change by hand lets the held steps go.
                    patternView.clearHeldSteps()
                    engine.selectPage(index)
                } label: {
                    pagePill(GridPaging.title(page: index), active: selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Steps \(GridPaging.title(page: index))")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .tooltip("Show steps \(GridPaging.title(page: index))")
            }
            Spacer(minLength: 12)
            Button {
                engine.toggleFollow()
            } label: {
                pagePill("FOLLOW", active: paging.follow)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Follow playhead")
            .accessibilityAddTraits(paging.follow ? .isSelected : [])
            .tooltip(paging.follow
                     ? "Follow is on: the page turns with the playhead"
                     : "Follow is off: the page stays where you put it")
        }
        .notMappable()
    }

    /// Selector pill (UI_GUIDELINES "Pill buttons").
    private func pagePill(_ label: String, active: Bool) -> some View {
        Text(label)
            .font(.mono(.subheadline, weight: .bold))
            .foregroundStyle(active ? .black : Color.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(active ? theme.accent : Color.primary.opacity(0.08))
            )
    }

    /// The cell under `point` and what the gesture needs to know of it;
    /// info is nil past the track's end (or outside every cell).
    private func hit(_ point: CGPoint) -> (GridCell?, StepCellInfo?) {
        guard let cell = hitTester.cell(at: point) else { return (nil, nil) }
        let track = Const.tracks[cell.row]
        let step = absoluteStep(column: cell.step)
        let info = patternView.stepCellInfo(track: track, step: step)
        return (cell, info)
    }

    /// Feed a pointer event to the gesture model. The pattern is written
    /// only when a stroke reaches a new cell (and `applyBrush` skips cells
    /// already in the target state) or the velocity changes, never once
    /// per pointer event.
    private func gestureChanged(_ value: DragGesture.Value) {
        let time = value.time.timeIntervalSinceReferenceDate
        if Self.isNewGesture(stored: strokeStart, startLocation: value.startLocation) {
            // A cancelled gesture that left state behind ends here.
            perform(gesture.cancel())
            resetGesture()
            strokeStart = value.startLocation
            if engine.modAssign.isPickingHits || engine.modAssign.isAssigningEnvelope {
                // Picking, or envelope assign mode: remember the press cell
                // only; nothing is painted.
                strokePage = engine.paging.clamped(masterLength: patternView.masterLength)
                pickPress = hitTester.cell(at: value.startLocation)
                return
            }
            // Hold the page for the whole drag (Follow waits for release).
            engine.holdsPage = true
            strokePage = engine.paging.clamped(masterLength: patternView.masterLength)
            let (cell, info) = hit(value.startLocation)
            let shift = NSEvent.modifierFlags.contains(.shift)
            perform(gesture.press(cell: cell, info: info, at: value.startLocation,
                                  time: time, shift: shift))
            startHoldTimer(pressTime: time)
            guard value.location != value.startLocation else { return }
        }
        if engine.modAssign.isPickingHits || engine.modAssign.isAssigningEnvelope { return }
        perform(gesture.move(to: hitTester.cell(at: value.location),
                             at: value.location, time: time))
    }

    /// After `StepGesture.holdTime`, tell the model the press was held,
    /// unless a newer press or a reset came first. The time passed is at
    /// least `pressTime + holdTime`, so a small offset between the event
    /// clock and `Date()` cannot swallow a still hold.
    private func startHoldTimer(pressTime: TimeInterval) {
        let generation = gestureGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(StepGesture.holdTime))
            guard generation == gestureGeneration else { return }
            let now = max(Date().timeIntervalSinceReferenceDate,
                          pressTime + StepGesture.holdTime)
            perform(gesture.holdElapsed(time: now))
        }
    }

    /// Carry out the model's actions in order. Columns map to absolute
    /// steps on the page the gesture started on.
    private func perform(_ actions: [StepGesture.Action]) {
        for action in actions {
            switch action {
            case .clearHeld:
                patternView.clearHeldSteps()
            case .select(let cell):
                onCellClick(Const.tracks[cell.row], cell.step)
            case .beginStroke:
                // A fresh key per stroke makes the whole stroke one undo step.
                patternView.strokeKey = "stroke-\(UUID())"
            case .brush(let cell, let active):
                patternView.applyBrush(track: Const.tracks[cell.row],
                                       step: absoluteStep(column: cell.step),
                                       active: active)
            case .beginVelocity(let cell, _):
                // One drag is one undo step; the `stroke-` prefix folds it
                // at any speed.
                velocityKey = "stroke-velocity-\(UUID())"
                dragged = DraggedStep(track: Const.tracks[cell.row],
                                      step: absoluteStep(column: cell.step))
            case .setVelocity(let cell, let units):
                patternView.setVelocity(track: Const.tracks[cell.row],
                                        steps: [absoluteStep(column: cell.step)],
                                        units: units, gestureKey: velocityKey)
            case .beginHeldVelocity:
                // One group drag is one undo step, offset from a snapshot
                // of the held steps taken here.
                velocityKey = "stroke-velocity-\(UUID())"
                heldDragStart = patternView.heldSteps.map {
                    HeldDragStart(track: $0.track, units: patternView.heldUnits())
                }
            case .offsetHeldVelocity(let delta):
                guard let start = heldDragStart else { break }
                patternView.offsetVelocity(track: start.track, from: start.units,
                                           by: delta, gestureKey: velocityKey)
            case .endVelocity:
                velocityKey = nil
                dragged = nil
                heldDragStart = nil
            case .toggleHeld(let cell):
                let track = Const.tracks[cell.row]
                // Only a step that became held opens the editor.
                if patternView.toggleHeld(track: track, step: absoluteStep(column: cell.step)) {
                    onHoldSteps(track)
                }
            }
        }
    }
}

/// Pencil and eraser cursors for the step grid: SF Symbols, 16 pt, a black
/// glyph over a 1 pt white outline in a 20x20 image, hotspot at the
/// bottom-left tip. Built once.
private extension NSCursor {
    @MainActor static let brushPencil = brushCursor(symbol: "pencil")
    @MainActor static let brushEraser = brushCursor(symbol: "eraser")

    static func brushCursor(symbol: String) -> NSCursor {
        let side: CGFloat = 20
        let base = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        func glyph(_ color: NSColor) -> NSImage? {
            NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(base.applying(.init(paletteColors: [color])))
        }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let black = glyph(.black), let white = glyph(.white) else { return false }
            let size = black.size
            let origin = NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2)
            // The outline: the white glyph stamped 1 pt around the black one.
            for dx in -1...1 {
                for dy in -1...1 where dx != 0 || dy != 0 {
                    white.draw(in: NSRect(origin: NSPoint(x: origin.x + CGFloat(dx), y: origin.y + CGFloat(dy)),
                                          size: size))
                }
            }
            black.draw(in: NSRect(origin: origin, size: size))
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 2, y: 18))
    }
}

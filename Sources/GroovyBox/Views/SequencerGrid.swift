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
    @Environment(\.theme) private var theme

    /// Coordinate space the rows report their cell-area frames in and the
    /// brush gesture reads locations in.
    static let coordinateSpaceName = "SequencerGrid"

    @State private var cellAreaFrames: [String: CGRect] = [:]
    /// The stroke in progress, nil between strokes.
    @State private var stroke: BrushStroke?
    /// True when the current drag started outside every cell; the whole
    /// drag is then ignored.
    @State private var strokeIgnored = false
    /// `startLocation` of the gesture the stroke state belongs to. A
    /// different start means a new gesture, so stale state from a
    /// cancelled one (which never calls `onEnded`) is discarded.
    @State private var strokeStart: CGPoint?
    /// The page the stroke started on; every cell of the stroke maps to
    /// it, even if the page changes during the drag.
    @State private var strokePage: GridPaging?
    /// True while a drag is live; SwiftUI resets it on both end and cancel.
    @GestureState private var dragging = false

    /// True when an event from a gesture starting at `startLocation`
    /// belongs to a different gesture than the one tracked by `stored`.
    static func isNewGesture(stored: CGPoint?, startLocation: CGPoint) -> Bool {
        stored != startLocation
    }

    var body: some View {
        let currentStep = engine.currentStep
        let stepsElapsed = engine.currentStepsElapsed
        let masterLength = patternView.masterLength
        let paging = engine.paging.clamped(masterLength: masterLength)
        let playheadColumn = paging.column(ofStep: currentStep)
        VStack(spacing: 0) {
            // Page buttons and FOLLOW, only when some track is over 16.
            if GridPaging.showsPages(masterLength: masterLength) {
                pageBar(paging: paging, masterLength: masterLength)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }

            // Beat markers
            HStack(spacing: 4) {
                // 76 plus the choke chip slot and its spacing in `TrackRow`.
                Color.clear.frame(width: 76 + ChokeChip.size + 8)
                ForEach(0..<GridPaging.pageSize, id: \.self) { column in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(column == playheadColumn
                              ? theme.accent
                              : (column % 4 == 0
                                 ? Color.primary.opacity(0.16)
                                 : Color.primary.opacity(0.08)))
                        .frame(height: 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6)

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
                    onCellClick: { column in onCellClick(track, column) }
                )
                .padding(.vertical, 2)
            }
        }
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
                .onChanged { value in brushChanged(value) }
                .onEnded { _ in resetStroke() }
        )
        .onChange(of: dragging) { _, isDragging in
            if !isDragging { resetStroke() }
        }
    }

    private func resetStroke() {
        patternView.strokeKey = nil
        stroke = nil
        strokeIgnored = false
        strokeStart = nil
        strokePage = nil
        engine.holdsPage = false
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

    /// "1-16" ... pills for the pages the master length needs, then FOLLOW.
    private func pageBar(paging: GridPaging, masterLength: Int) -> some View {
        HStack(spacing: 6) {
            // Lines the first pill up with the beat markers (their inset
            // plus their spacing 4, minus this row's spacing 6).
            Color.clear.frame(width: 76 + ChokeChip.size + 8 + 4 - 6, height: 1)
            ForEach(0..<GridPaging.pageCount(masterLength: masterLength), id: \.self) { index in
                let selected = index == paging.page
                Button {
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

    /// Start or continue a stroke. The pattern is written only when the
    /// stroke reaches a new cell (and `applyBrush` skips cells already in
    /// the target state), never once per pointer event.
    private func brushChanged(_ value: DragGesture.Value) {
        if Self.isNewGesture(stored: strokeStart, startLocation: value.startLocation) {
            stroke = nil
            strokeIgnored = false
            strokeStart = value.startLocation
            // Hold the page for the whole drag (Follow waits for release).
            engine.holdsPage = true
            strokePage = engine.paging.clamped(masterLength: patternView.masterLength)
        }
        let tester = hitTester
        if stroke == nil {
            guard !strokeIgnored else { return }
            guard let start = tester.cell(at: value.startLocation) else {
                strokeIgnored = true
                return
            }
            // The tester works in columns of the visible page; the
            // pattern is written at the absolute step. Past-end cells
            // are rejected by the model (`applyBrush`).
            let track = Const.tracks[start.row]
            let step = absoluteStep(column: start.step)
            // A drag that starts on a past-end cell is ignored, so its
            // hidden step never decides paint or erase.
            guard step < patternView.length(for: track) else {
                strokeIgnored = true
                return
            }
            let newStroke = BrushStroke(
                start: start,
                startState: patternView.brushState(track: track, step: step))
            stroke = newStroke
            // A fresh key per stroke makes the whole stroke one undo step.
            patternView.strokeKey = "stroke-\(UUID())"
            onCellClick(track, start.step)
            patternView.applyBrush(track: track, step: step, active: newStroke.value)
        }
        guard var current = stroke, let cell = tester.cell(at: value.location) else { return }
        for reached in current.extend(to: cell) {
            patternView.applyBrush(track: Const.tracks[reached.row],
                                   step: absoluteStep(column: reached.step),
                                   active: current.value)
        }
        stroke = current
    }
}

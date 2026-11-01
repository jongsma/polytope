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
    /// True while a drag is live; SwiftUI resets it on both end and cancel.
    @GestureState private var dragging = false

    /// True when an event from a gesture starting at `startLocation`
    /// belongs to a different gesture than the one tracked by `stored`.
    static func isNewGesture(stored: CGPoint?, startLocation: CGPoint) -> Bool {
        stored != startLocation
    }

    var body: some View {
        let currentStep = engine.currentStep
        VStack(spacing: 0) {
            // Beat markers
            HStack(spacing: 4) {
                // 76 plus the choke chip slot and its spacing in `TrackRow`.
                Color.clear.frame(width: 76 + ChokeChip.size + 8)
                ForEach(0..<Const.steps, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(step == currentStep
                              ? theme.accent
                              : (step % 4 == 0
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
                    currentStep: currentStep,
                    onSelect: { onSelectTrack(track) },
                    cursorStep: cursorStep,
                    cursorVisible: cursorVisible,
                    onCellClick: { step in onCellClick(track, step) }
                )
                .padding(.vertical, 2)
            }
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
    }

    private var hitTester: GridHitTester {
        GridHitTester(rows: Const.tracks.map { cellAreaFrames[$0] ?? .null },
                      steps: Const.steps, spacing: 4)
    }

    /// Start or continue a stroke. The pattern is written only when the
    /// stroke reaches a new cell (and `applyBrush` skips cells already in
    /// the target state), never once per pointer event.
    private func brushChanged(_ value: DragGesture.Value) {
        if Self.isNewGesture(stored: strokeStart, startLocation: value.startLocation) {
            stroke = nil
            strokeIgnored = false
            strokeStart = value.startLocation
        }
        let tester = hitTester
        if stroke == nil {
            guard !strokeIgnored else { return }
            guard let start = tester.cell(at: value.startLocation) else {
                strokeIgnored = true
                return
            }
            let track = Const.tracks[start.row]
            let newStroke = BrushStroke(
                start: start,
                startState: patternView.brushState(track: track, step: start.step))
            stroke = newStroke
            // A fresh key per stroke makes the whole stroke one undo step.
            patternView.strokeKey = "stroke-\(UUID())"
            onCellClick(track, start.step)
            patternView.applyBrush(track: track, step: start.step, active: newStroke.value)
        }
        guard var current = stroke, let cell = tester.cell(at: value.location) else { return }
        for reached in current.extend(to: cell) {
            patternView.applyBrush(track: Const.tracks[reached.row],
                                   step: reached.step,
                                   active: current.value)
        }
        stroke = current
    }
}

import SwiftUI

/// Per-step pitch editor for any track running a tonal engine. Reads
/// and writes `track.notes` via `PatternView`. Track colour comes from
/// `theme.trackColor(track)`, so the editor reads as kick / snare / bass
/// / etc. depending on which lane is selected.
struct PitchEditor: View {
    @Bindable var patternView: PatternView
    /// Read for `paging`: the editor shows the grid's visible page.
    let engine: SequencerEngine
    let track: String
    @State private var selectedOctave = 2

    private let noteNames = ["C", "D", "E", "F", "G", "A", "B"]
    @Environment(\.theme) private var theme

    private var trackColor: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }
    private var trackLabel: String {
        Const.trackLabels[track] ?? track.uppercased()
    }

    var body: some View {
        VStack(spacing: 12) {
            // Header with octave selector
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(trackColor)
                        .frame(width: 8, height: 8)
                    Text("\(trackLabel) PITCH")
                        .font(.mono(.title3, weight: .bold))
                        .foregroundStyle(trackColor)
                }

                Spacer()

                Text("RANGE")
                    .font(.mono(.subheadline))
                    .foregroundStyle(Color.secondary)

                HStack(spacing: 4) {
                    ForEach(1...3, id: \.self) { octave in
                        Button {
                            selectedOctave = octave
                        } label: {
                            Text("C\(octave)-B\(octave)")
                                .font(.mono(.headline, weight: octave == selectedOctave ? .bold : .semibold))
                                .foregroundStyle(octave == selectedOctave ? .black : Color.secondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(octave == selectedOctave ? trackColor : Color.primary.opacity(0.08))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    fillAllWithLastNote()
                } label: {
                    Text("FILL ALL")
                        .font(.mono(.headline, weight: .semibold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.mantle, lineWidth: 1.5)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)

            // 16 pitch slider columns. Outer HStack mirrors the mini step
            // lane's structure (56pt leading column + 4pt spacing in a
            // flat HStack with .padding(.horizontal, 24) outside) so the
            // 16 columns line up with the step lane above and the main
            // sequencer grid up top.
            let notes = patternView.notes(for: track)
            let length = patternView.length(for: track)
            let paging = engine.paging.clamped(masterLength: patternView.masterLength)
            HStack(spacing: 4) {
                VStack(spacing: 0) {
                    ForEach(noteNames.reversed(), id: \.self) { note in
                        Text(note)
                            .font(.mono(.subheadline, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(width: 56)

                ForEach(0..<GridPaging.pageSize, id: \.self) { column in
                    let step = paging.absoluteStep(column: column)
                    if paging.isPastEnd(column: column, length: length) {
                        // Past the track's end (R16): not editable.
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.primary.opacity(0.08))
                            .opacity(0.3)
                            .pastEndStripes(cornerRadius: 10)
                            .allowsHitTesting(false)
                            .accessibilityElement()
                            .accessibilityLabel("\(trackLabel) step \(step + 1), past the end")
                    } else {
                        let isActive = patternView.isStepActive(track: track, step: step)
                        let noteName = step < notes.count ? notes[step] : "C2"
                        PitchSlider(
                            noteName: noteName,
                            isActive: isActive,
                            octave: selectedOctave,
                            noteNames: noteNames,
                            trackColor: trackColor,
                            onNoteOn: { newNote in
                                noteOn(step: step, note: newNote)
                            },
                            onDeactivate: {
                                patternView.setStep(track: track, step: step, active: false)
                            }
                        )
                    }
                }
            }
            .padding(.horizontal, 24)
        }
        .padding(.vertical, 16)
    }

    /// Set the note and turn the step on as one undo step. Keyed like
    /// `setNote`, so a drag along the slider stays one step.
    private func noteOn(step: Int, note: String) {
        let notes = patternView.notes(for: track)
        let noteChanged = step < notes.count && notes[step] != note
        guard noteChanged || !patternView.isStepActive(track: track, step: step) else { return }
        patternView.edit(PatternEdit(name: "Edit Note", tracks: [track],
                                     coalesceKey: "pitch-\(track)", includesSound: false)) {
            patternView.setNote(track: track, step: step, note: note)
            patternView.setStep(track: track, step: step, active: true)
        }
    }

    private func fillAllWithLastNote() {
        // Over the track's whole length, not just the visible page.
        let notes = patternView.notes(for: track)
        let length = min(patternView.length(for: track), notes.count)
        guard let firstActive = (0..<length).first(where: {
            patternView.isStepActive(track: track, step: $0)
        }), firstActive < notes.count else { return }
        let note = notes[firstActive]
        patternView.edit(PatternEdit(name: "Edit Note", tracks: [track],
                                     coalesceKey: nil, includesSound: false)) {
            for i in 0..<length {
                if patternView.isStepActive(track: track, step: i) {
                    patternView.setNote(track: track, step: i, note: note)
                }
            }
        }
    }
}

struct PitchSlider: View {
    let noteName: String
    let isActive: Bool
    let octave: Int
    let noteNames: [String]
    let trackColor: Color
    /// Sets the note and activates the step.
    let onNoteOn: (String) -> Void
    let onDeactivate: () -> Void

    var body: some View {
        GeometryReader { geo in
            let totalHeight = geo.size.height
            let noteCount = noteNames.count
            let slotHeight = totalHeight / CGFloat(noteCount)
            let handle = PitchHandle.place(noteName: noteName, shownOctave: octave)
            let thumbY = totalHeight - (CGFloat(handle.letterIndex) + 0.5) * slotHeight
            let inShownOctave = handle.relation == .same

            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.08))
                    .opacity(isActive ? 1.0 : 0.3)

                if isActive {
                    // A note outside the shown octave sits at its letter
                    // height, faded, with an up or down mark (Addendum 2).
                    RoundedRectangle(cornerRadius: 8)
                        .fill(trackColor.opacity(inShownOctave ? 1.0 : PitchHandle.otherOctaveOpacity))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(trackColor, lineWidth: inShownOctave ? 0 : 1.5)
                        )
                        .frame(height: 32)
                        .padding(.horizontal, 4)
                        .position(x: geo.size.width / 2, y: thumbY)
                        .overlay(
                            HStack(spacing: 1) {
                                Text(noteName)
                                    .font(.mono(.title3, weight: .heavy))
                                if let mark = handle.relation.symbolName {
                                    Image(systemName: mark)
                                        .font(.system(size: 9, weight: .heavy))
                                }
                            }
                            .foregroundStyle(.black.opacity(inShownOctave ? 1.0 : 0.75))
                            .position(x: geo.size.width / 2, y: thumbY)
                        )
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isActive
                ? PitchHandle.accessibilityLabel(noteName: noteName, shownOctave: octave)
                : "Step off")
            // Click / drag anywhere on the slider sets the note AND
            // activates the step. Double-click disables the step.
            // SimultaneousGesture lets the tap-count-2 fire alongside the
            // zero-distance drag (a plain `.onTapGesture(count: 2)`
            // modifier would be eaten by the drag).
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            let y = drag.location.y
                            let index = Int((totalHeight - y) / slotHeight)
                            let clamped = max(0, min(noteCount - 1, index))
                            let newNote = "\(noteNames[clamped])\(octave)"
                            onNoteOn(newNote)
                        },
                    TapGesture(count: 2)
                        .onEnded { onDeactivate() }
                )
            )
        }
    }
}

/// Where a step's note sits in the pitch window, which shows one octave
/// at a time (RANGE). The handle goes at the note's letter row; a note in
/// another octave is marked above or below instead of looking like the
/// shown octave's note of the same letter. Note names are a natural
/// letter and an octave digit ("C2", `Const.bassNoteNames`); a sharp or
/// flat sign after the letter is skipped.
struct PitchHandle: Equatable {
    enum Relation: Equatable {
        case same, above, below

        /// The handle's small mark; nil for the shown octave.
        var symbolName: String? {
            switch self {
            case .same: nil
            case .above: "arrowtriangle.up.fill"
            case .below: "arrowtriangle.down.fill"
            }
        }
    }

    static let letters = ["C", "D", "E", "F", "G", "A", "B"]
    /// Fill opacity of a handle outside the shown octave.
    static let otherOctaveOpacity = 0.4
    /// Octaves the parse accepts; anything else counts as the shown octave.
    static let validOctaves = -1...10

    /// Row from the bottom: 0 = C ... 6 = B.
    let letterIndex: Int
    let relation: Relation
    /// Octaves between the note and the shown octave (0 when same).
    let octaveDistance: Int

    static func place(noteName: String, shownOctave: Int) -> PitchHandle {
        let letter = String(noteName.prefix(1)).uppercased()
        let index = letters.firstIndex(of: letter) ?? 0
        let rest = noteName.dropFirst().drop { $0 == "#" || $0 == "b" }
        // A damaged or crafted file may hold any text: accept only a
        // sane octave, so `octave - shownOctave` and `abs` cannot trap.
        guard let octave = Int(rest), validOctaves.contains(octave),
              validOctaves.contains(shownOctave) else {
            return PitchHandle(letterIndex: index, relation: .same, octaveDistance: 0)
        }
        let delta = octave - shownOctave
        let relation: Relation = delta > 0 ? .above : (delta < 0 ? .below : .same)
        return PitchHandle(letterIndex: index, relation: relation, octaveDistance: abs(delta))
    }

    /// "C3", "C3, one octave above", "C1, two octaves below".
    static func accessibilityLabel(noteName: String, shownOctave: Int) -> String {
        let handle = place(noteName: noteName, shownOctave: shownOctave)
        let direction: String
        switch handle.relation {
        case .same: return noteName
        case .above: direction = "above"
        case .below: direction = "below"
        }
        let count = handle.octaveDistance == 1 ? "one octave"
            : handle.octaveDistance == 2 ? "two octaves"
            : "\(handle.octaveDistance) octaves"
        return "\(noteName), \(count) \(direction)"
    }
}

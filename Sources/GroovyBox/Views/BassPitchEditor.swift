import SwiftUI

struct BassPitchEditor: View {
    @Bindable var patternView: PatternView
    @State private var selectedOctave = 2

    private let noteNames = ["C", "D", "E", "F", "G", "A", "B"]
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            // Header with octave selector
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(theme.bass)
                        .frame(width: 8, height: 8)
                    Text("BASS PITCH")
                        .font(.mono(16, weight: .bold))
                        .foregroundStyle(theme.bass)
                }

                Spacer()

                Text("RANGE")
                    .font(.mono(13))
                    .foregroundStyle(Color.secondary)

                HStack(spacing: 4) {
                    ForEach(1...3, id: \.self) { octave in
                        Button {
                            selectedOctave = octave
                        } label: {
                            Text("C\(octave)-B\(octave)")
                                .font(.mono(14, weight: octave == selectedOctave ? .bold : .semibold))
                                .foregroundStyle(octave == selectedOctave ? .black : Color.secondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(octave == selectedOctave ? theme.bass : Color.primary.opacity(0.08))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    fillAllWithLastNote()
                } label: {
                    Text("FILL ALL")
                        .font(.mono(14, weight: .semibold))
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

            // Vertical sliders
            HStack(spacing: 0) {
                // Y-axis note labels
                VStack(spacing: 0) {
                    ForEach(noteNames.reversed(), id: \.self) { note in
                        Text(note)
                            .font(.mono(13, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(width: 36)

                // 16 slider columns
                HStack(spacing: 4) {
                    ForEach(0..<Const.steps, id: \.self) { step in
                        let isActive = patternView.isStepActive(track: "bass", step: step)
                        PitchSlider(
                            noteName: patternView.bassNotes[step],
                            isActive: isActive,
                            octave: selectedOctave,
                            noteNames: noteNames,
                            onNoteChanged: { newNote in
                                patternView.setBassNote(step: step, note: newNote)
                            },
                            onActivate: {
                                if !isActive {
                                    patternView.setStep(track: "bass", step: step, active: true)
                                }
                            },
                            onDeactivate: {
                                patternView.setStep(track: "bass", step: step, active: false)
                            }
                        )
                    }
                }
                .padding(.trailing, 24)
            }
        }
        .padding(.vertical, 16)
    }

    private func fillAllWithLastNote() {
        guard let firstActive = (0..<Const.steps).first(where: {
            patternView.isStepActive(track: "bass", step: $0)
        }) else { return }
        let note = patternView.bassNotes[firstActive]
        for i in 0..<Const.steps {
            if patternView.isStepActive(track: "bass", step: i) {
                patternView.setBassNote(step: i, note: note)
            }
        }
    }
}

struct PitchSlider: View {
    let noteName: String
    let isActive: Bool
    let octave: Int
    let noteNames: [String]
    let onNoteChanged: (String) -> Void
    let onActivate: () -> Void
    let onDeactivate: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            let totalHeight = geo.size.height
            let noteCount = noteNames.count
            let slotHeight = totalHeight / CGFloat(noteCount)
            let noteIndex = noteIndexFromName(noteName)
            let thumbY = totalHeight - (CGFloat(noteIndex) + 0.5) * slotHeight

            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.08))
                    .opacity(isActive ? 1.0 : 0.3)

                if isActive {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.bass)
                        .frame(height: 32)
                        .padding(.horizontal, 4)
                        .position(x: geo.size.width / 2, y: thumbY)
                        .overlay(
                            Text(noteName)
                                .font(.mono(15, weight: .heavy))
                                .foregroundStyle(.black)
                                .position(x: geo.size.width / 2, y: thumbY)
                        )
                }
            }
            // Click / drag anywhere on the slider sets the note AND
            // activates the step. Avoids the two-action chore of toggling
            // the step in the main grid first, then nudging the pitch.
            // Double-click disables the step.
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let y = drag.location.y
                        let index = Int((totalHeight - y) / slotHeight)
                        let clamped = max(0, min(noteCount - 1, index))
                        let newNote = "\(noteNames[clamped])\(octave)"
                        onNoteChanged(newNote)
                        onActivate()
                    }
            )
            .onTapGesture(count: 2) {
                onDeactivate()
            }
        }
    }

    private func noteIndexFromName(_ name: String) -> Int {
        let letter = String(name.prefix(1))
        return noteNames.firstIndex(of: letter) ?? 0
    }
}

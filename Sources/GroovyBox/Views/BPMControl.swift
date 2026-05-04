import SwiftUI

struct BPMControl: View {
    @Binding var bpm: Double
    @State private var isEditing = false
    @State private var editText = ""
    @State private var dragStartBPM: Double = 0

    private let bpmRange: ClosedRange<Double> = 40...300

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Text("BPM")
                .font(.mono(.headline))
                .foregroundStyle(.secondary)

            if isEditing {
                TextField("", text: $editText)
                    .font(.mono(.title3, weight: .semibold))
                    .foregroundStyle(theme.hihat)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 40)
                    .onSubmit {
                        if let val = Double(editText) {
                            bpm = min(max(val, bpmRange.lowerBound), bpmRange.upperBound)
                        }
                        isEditing = false
                    }
                    .onExitCommand {
                        isEditing = false
                    }
            } else {
                Text("\(Int(bpm))")
                    .font(.mono(.title3, weight: .semibold))
                    .foregroundStyle(theme.hihat)
                    .onTapGesture {
                        editText = "\(Int(bpm))"
                        isEditing = true
                    }
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { drag in
                                if dragStartBPM == 0 { dragStartBPM = bpm }
                                let delta = -drag.translation.height / 3
                                bpm = min(max(dragStartBPM + delta, bpmRange.lowerBound), bpmRange.upperBound)
                            }
                            .onEnded { _ in
                                dragStartBPM = 0
                            }
                    )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassBackground()
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tempo")
        .accessibilityValue("\(Int(bpm)) BPM")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: bpm = min(bpmRange.upperBound, bpm + 1)
            case .decrement: bpm = max(bpmRange.lowerBound, bpm - 1)
            @unknown default: break
            }
        }
        .tooltip("Tempo (BPM) -- drag to adjust, click to type")
    }
}

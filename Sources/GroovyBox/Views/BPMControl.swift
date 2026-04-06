import SwiftUI

struct BPMControl: View {
    @Binding var bpm: Double
    @State private var isEditing = false
    @State private var editText = ""
    @State private var dragStartBPM: Double = 0

    private let bpmRange: ClosedRange<Double> = 40...300

    var body: some View {
        HStack(spacing: 8) {
            if isEditing {
                TextField("", text: $editText)
                    .font(GroovyTheme.mono(36, weight: .light))
                    .foregroundStyle(GroovyTheme.hihat)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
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
                    .font(GroovyTheme.mono(36, weight: .light))
                    .foregroundStyle(GroovyTheme.hihat)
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

            Text("BPM")
                .font(GroovyTheme.mono(12))
                .foregroundStyle(GroovyTheme.overlay1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(GroovyTheme.mantle)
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
    }
}

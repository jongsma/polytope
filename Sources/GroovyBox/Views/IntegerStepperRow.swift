// Sources/GroovyBox/Views/IntegerStepperRow.swift
import SwiftUI

/// Labelled Stepper row used by the AlgorithmControls panels for
/// integer pattern parameters (BEATS, STEPS, ROTATE, ORDER, OFFSET,
/// K1/N1/K2/N2). Replaces the previous "KnobView with Int(...) cast"
/// pattern. The label sits on the left, the value readout sits inside
/// the stepper's label slot on the right.
struct IntegerStepperRow: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            Text(label)
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Stepper(value: $value, in: range, step: 1) {
                Text("\(value)")
                    .font(.mono(.callout, weight: .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 30, alignment: .trailing)
            }
            .labelsHidden()
        }
    }
}

/// RULE-specific stepper row pairing a TextField with a Stepper.
/// 0..255 is too wide for stepper-only entry, so users can type the
/// rule number directly. The `.onChange` clamp guards typed values
/// outside the range. SwiftUI's `Stepper(in:)` already clamps its own
/// +/- presses; the clamp is only needed for the TextField path.
struct RuleStepperRow: View {
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            Text("RULE")
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            TextField("", value: $value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 56)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .onChange(of: value) {
                    value = min(range.upperBound, max(range.lowerBound, value))
                }
            Stepper("", value: $value, in: range, step: 1)
                .labelsHidden()
        }
    }
}

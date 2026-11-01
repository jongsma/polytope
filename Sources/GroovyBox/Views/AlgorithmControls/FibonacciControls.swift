import SwiftUI

struct FibonacciControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var begin: Int = 0
    @State private var end: Int = 55
    @State private var wrap: Bool = false
    @State private var rotate: Double = 0

    /// Seeds the @State from the model so a freshly created view (the
    /// editor re-creates it after a roll or Back) starts on the real
    /// values and its onChange handlers never see a load-time change.
    init(track: String, patternView: PatternView, color: Color) {
        self.track = track
        self.patternView = patternView
        self.color = color
        if case .fibonacci(let gen) = patternView.rhythmMode(for: track) {
            _begin = State(initialValue: gen.begin)
            _end = State(initialValue: gen.end)
            _wrap = State(initialValue: gen.wrap)
        }

        _rotate = State(initialValue: Double(patternView.patternOffset(for: track)))
    }

    /// Generator for the current fields at the live step count; drives
    /// the resolved-positions readout.
    private var generator: FibonacciGenerator {
        FibonacciGenerator(begin: begin, end: end, wrap: wrap, totalSteps: patternView.length(for: track))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            rangeField(label: "BEGIN", value: $begin, bounds: 0...end)
            rangeField(label: "END", value: $end, bounds: begin...FibonacciGenerator.maxValue)

            VStack(alignment: .leading, spacing: 4) {
                Text("WRAP")
                    .font(.mono(.caption))
                    .foregroundStyle(.secondary)
                Toggle("Wrap", isOn: $wrap)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .tint(color)
                    .tooltip("Fold numbers past the step length back onto the grid (step 17 lands on step 1 of 16). Off drops them.")
                    .accessibilityLabel("Wrap Fibonacci numbers past the step length")
            }

            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.length(for: track) - 1), color: color)

            VStack(alignment: .leading, spacing: 4) {
                Text("STEPS " + positionsText)
                    .font(.mono(.subheadline))
                    .foregroundStyle(.secondary)
                if !overflowText.isEmpty {
                    Text((wrap ? "WRAPS " : "DROPPED ") + overflowText)
                        .font(.mono(.caption))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                }
            }
            .lineLimit(2)
            .truncationMode(.tail)
            .frame(maxWidth: 320, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: begin) { applyGenerator() }
        .onChange(of: end) { applyGenerator() }
        .onChange(of: wrap) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    /// Editable integer field plus a stepper that jumps to the adjacent
    /// Fibonacci number, since values grow too fast to step by one.
    /// `bounds` keeps BEGIN at or below END (and vice versa).
    private func rangeField(label: String, value: Binding<Int>, bounds: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField("", value: Binding(
                    get: { value.wrappedValue },
                    set: {
                        let snapped = FibonacciGenerator.nearest(to: $0)
                        value.wrappedValue = min(max(snapped, bounds.lowerBound), bounds.upperBound)
                    }
                ), format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 112)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .font(.mono(.body))
                Stepper(label) {
                    let next = FibonacciGenerator.next(after: value.wrappedValue)
                    if bounds.contains(next) { value.wrappedValue = next }
                } onDecrement: {
                    let previous = FibonacciGenerator.previous(before: value.wrappedValue)
                    if bounds.contains(previous) { value.wrappedValue = previous }
                }
                .labelsHidden()
            }
        }
        .tooltip(label == "BEGIN"
                 ? "Lowest Fibonacci number in the range. Typed values snap to the nearest Fibonacci number; arrows jump to the adjacent one. Capped at END."
                 : "Highest Fibonacci number in the range, up to 4807526976. Typed values snap to the nearest Fibonacci number; arrows jump to the adjacent one. Never below BEGIN.")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fibonacci range \(label.lowercased())")
    }

    private var positionsText: String {
        let positions = generator.positions
        return positions.isEmpty ? "none" : positions.map(String.init).joined(separator: " ")
    }

    /// Values past the step length: "value:step" when wrapped so the
    /// fold is visible, bare values when dropped.
    private var overflowText: String {
        let steps = patternView.length(for: track)
        guard steps > 0 else { return "" }
        return generator.overflow
            .map { wrap ? "\($0):\($0 % steps)" : "\($0)" }
            .joined(separator: " ")
    }

    private func applyGenerator() {
        patternView.setRhythmMode(track: track, mode: .fibonacci(generator))
    }

    private func loadFromMode() {
        if case .fibonacci(let gen) = patternView.rhythmMode(for: track) {
            begin = gen.begin
            end = gen.end
            wrap = gen.wrap
        }
        rotate = Double(patternView.patternOffset(for: track))
    }
}

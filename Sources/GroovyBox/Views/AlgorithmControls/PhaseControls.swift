import SwiftUI

struct PhaseControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var offset: Double = 0
    @State private var panSpread: Double = 0.6
    @State private var timbreDrift: Double = 0.15
    @State private var rotate: Double = 0

    var body: some View {
        HStack(spacing: 12) {
            KnobView(label: "OFFSET", value: $offset,
                     range: 0...Double(patternView.stepCount - 1), color: color)
            KnobView(label: "PAN SPREAD", value: $panSpread, range: 0...1, color: color)
            KnobView(label: "TIMBRE DRIFT", value: $timbreDrift, range: 0...1, color: color)
            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: offset) { applyGenerator() }
        .onChange(of: panSpread) {
            patternView.setPanSpread(track: track, spread: Float(panSpread))
        }
        .onChange(of: timbreDrift) {
            patternView.setTimbreDrift(track: track, drift: Float(timbreDrift))
        }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        // Read source from existing PhaseGenerator to avoid corruption
        // (patternView.steps returns the combined OR, not the original source)
        let source: [Bool]
        if case .phase(let existing) = patternView.rhythmMode(for: track) {
            source = existing.source
        } else {
            source = patternView.steps(for: track)
        }
        let gen = PhaseGenerator(source: source, offset: Int(offset))
        patternView.setRhythmMode(track: track, mode: .phase(gen))
    }

    private func loadFromMode() {
        if case .phase(let gen) = patternView.rhythmMode(for: track) {
            offset = Double(gen.offset)
        }
        panSpread = Double(patternView.panSpread(for: track))
        timbreDrift = Double(patternView.timbreDrift(for: track))
        rotate = Double(patternView.patternOffset(for: track))
    }
}

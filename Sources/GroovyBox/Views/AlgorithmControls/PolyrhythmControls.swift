import SwiftUI

struct PolyrhythmControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var k1: Double = 3
    @State private var n1: Double = 8
    @State private var k2: Double = 4
    @State private var n2: Double = 8
    @State private var panSpread: Double = 0.6
    @State private var timbreDrift: Double = 0.15
    @State private var rotate: Double = 0

    /// Seeds the @State from the model so a freshly created view (the
    /// editor re-creates it after a roll or Back) starts on the real
    /// values and its onChange handlers never see a load-time change.
    init(track: String, patternView: PatternView, color: Color) {
        self.track = track
        self.patternView = patternView
        self.color = color
        if case .polyrhythm(let gen) = patternView.rhythmMode(for: track) {
            _k1 = State(initialValue: Double(gen.k1))
            _n1 = State(initialValue: Double(gen.n1))
            _k2 = State(initialValue: Double(gen.k2))
            _n2 = State(initialValue: Double(gen.n2))
        }
        _panSpread = State(initialValue: Double(patternView.panSpread(for: track)))
        _timbreDrift = State(initialValue: Double(patternView.timbreDrift(for: track)))
        _rotate = State(initialValue: Double(patternView.patternOffset(for: track)))
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 24) {
                VStack(spacing: 4) {
                    Text("STEM A")
                        .font(.mono(.callout, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    HStack(spacing: 12) {
                        KnobView(label: "K1", value: $k1, range: 0...max(1, Double(n1.rounded())), color: color)
                        KnobView(label: "N1", value: $n1, range: 1...Double(Const.maxSteps), color: color)
                    }
                }

                VStack(spacing: 4) {
                    Text("STEM B")
                        .font(.mono(.callout, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    HStack(spacing: 12) {
                        KnobView(label: "K2", value: $k2, range: 0...max(1, Double(n2.rounded())), color: color)
                        KnobView(label: "N2", value: $n2, range: 1...Double(Const.maxSteps), color: color)
                    }
                }
            }

            HStack(spacing: 12) {
                KnobView(label: "PAN SPREAD", value: $panSpread, range: 0...1, color: color)
                KnobView(label: "TIMBRE DRIFT", value: $timbreDrift, range: 0...1, color: color)
                KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.length(for: track) - 1), color: color)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: k1) { applyGenerator() }
        .onChange(of: n1) { applyGenerator() }
        .onChange(of: k2) { applyGenerator() }
        .onChange(of: n2) { applyGenerator() }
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
        let gen = PolyrhythmGenerator(k1: Int(k1), n1: Int(n1), k2: Int(k2), n2: Int(n2))
        patternView.setRhythmMode(track: track, mode: .polyrhythm(gen))
    }

    private func loadFromMode() {
        if case .polyrhythm(let gen) = patternView.rhythmMode(for: track) {
            k1 = Double(gen.k1)
            n1 = Double(gen.n1)
            k2 = Double(gen.k2)
            n2 = Double(gen.n2)
        }
        panSpread = Double(patternView.panSpread(for: track))
        timbreDrift = Double(patternView.timbreDrift(for: track))
        rotate = Double(patternView.patternOffset(for: track))
    }
}

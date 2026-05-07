import SwiftUI

struct PolyrhythmControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var k1: Int = 3
    @State private var n1: Int = 8
    @State private var k2: Int = 4
    @State private var n2: Int = 8
    @State private var panSpread: Double = 0.6
    @State private var timbreDrift: Double = 0.15
    @State private var rotate: Int = 0

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 4) {
                    Text("STEM A")
                        .font(.mono(.callout, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    HStack(spacing: 12) {
                        IntegerStepperRow(label: "K1",
                                          value: $k1,
                                          range: 0...patternView.stepCount)
                        IntegerStepperRow(label: "N1",
                                          value: $n1,
                                          range: 1...Const.maxSteps)
                    }
                }

                VStack(spacing: 4) {
                    Text("STEM B")
                        .font(.mono(.callout, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                    HStack(spacing: 12) {
                        IntegerStepperRow(label: "K2",
                                          value: $k2,
                                          range: 0...patternView.stepCount)
                        IntegerStepperRow(label: "N2",
                                          value: $n2,
                                          range: 1...Const.maxSteps)
                    }
                }
            }

            HStack(spacing: 12) {
                KnobView(label: "PAN SPREAD", value: $panSpread, range: 0...1, color: color)
                KnobView(label: "TIMBRE DRIFT", value: $timbreDrift, range: 0...1, color: color)
                IntegerStepperRow(label: "ROTATE",
                                  value: $rotate,
                                  range: 0...(patternView.stepCount - 1))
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
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = PolyrhythmGenerator(k1: k1, n1: n1, k2: k2, n2: n2)
        patternView.setRhythmMode(track: track, mode: .polyrhythm(gen))
    }

    private func loadFromMode() {
        if case .polyrhythm(let gen) = patternView.rhythmMode(for: track) {
            k1 = gen.k1
            n1 = gen.n1
            k2 = gen.k2
            n2 = gen.n2
        }
        panSpread = Double(patternView.panSpread(for: track))
        timbreDrift = Double(patternView.timbreDrift(for: track))
        rotate = patternView.patternOffset(for: track)
    }
}

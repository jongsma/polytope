import SwiftUI

struct DynamicsPanel: View {
    @State var threshold: Double = -12
    @State var ratio: Double = 4
    @State var attack: Double = 3
    @State var release: Double = 0
    @State var makeup: Double = 0
    @State var mix: Double = 1.0
    @State var ceiling: Double = -0.3
    @State var bypassed: Bool = false
    @State private var grDb: Float = 0

    let chain: MasterBusChain
    let onChanged: ([String: Double]) -> Void

    private let meterTimer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private let ledCount = 12
    private let maxGR: Float = 24

    var body: some View {
        VStack(spacing: 8) {
            Button {
                bypassed.toggle()
                pushParams()
            } label: {
                Text("DYNAMICS")
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(bypassed ? GroovyTheme.overlay1 : GroovyTheme.base)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(
                        bypassed ? GroovyTheme.surface0 : GroovyTheme.accent))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                // Compressor knobs + GR meter side by side
                VStack(spacing: 4) {
                    Text("COMPRESSOR")
                        .font(GroovyTheme.mono(9, weight: .semibold))
                        .foregroundStyle(GroovyTheme.overlay0)
                    HStack(alignment: .top, spacing: 12) {
                        KnobView(label: "THRESH", value: $threshold,
                                 range: -40...0, color: GroovyTheme.accent)
                        KnobView(label: "RATIO", value: $ratio,
                                 range: 1...20, color: GroovyTheme.accent)
                        KnobView(label: "ATTACK", value: $attack,
                                 range: 0.1...30, color: GroovyTheme.accent)
                        KnobView(label: "RELEASE", value: $release,
                                 range: 0...1200, color: GroovyTheme.accent)
                        KnobView(label: "MAKEUP", value: $makeup,
                                 range: 0...20, color: GroovyTheme.accent)
                        KnobView(label: "MIX", value: $mix,
                                 range: 0...1, color: GroovyTheme.accent)
                        grMeter
                    }
                }

                Divider().frame(height: 50)

                // Limiter
                VStack(spacing: 4) {
                    Text("LIMITER")
                        .font(GroovyTheme.mono(9, weight: .semibold))
                        .foregroundStyle(GroovyTheme.overlay0)
                    KnobView(label: "CEILING", value: $ceiling,
                             range: -3...0, color: GroovyTheme.accent)
                }
            }
        }
        .onReceive(meterTimer) { _ in
            grDb = chain.gainReductionDb
        }
        .onChange(of: threshold) { pushParams() }
        .onChange(of: ratio) { pushParams() }
        .onChange(of: attack) { pushParams() }
        .onChange(of: release) { pushParams() }
        .onChange(of: makeup) { pushParams() }
        .onChange(of: mix) { pushParams() }
        .onChange(of: ceiling) { pushParams() }
    }

    // GR meter: LEDs light from top down (like a needle dropping).
    // Top LED = 0 dB (always lit as reference), bottom LED = max GR.
    // As gain reduction increases, more LEDs light downward.
    private var grMeter: some View {
        VStack(spacing: 2) {
            Text("GR")
                .font(GroovyTheme.mono(8, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay0)
            ForEach(0..<ledCount, id: \.self) { i in
                let ledDb = maxGR * Float(i + 1) / Float(ledCount)
                let lit = grDb >= ledDb
                RoundedRectangle(cornerRadius: 1)
                    .fill(lit ? ledColor(ledDb) : GroovyTheme.surface0)
                    .frame(width: 14, height: 3)
            }
        }
        .frame(width: 20)
    }

    private func ledColor(_ db: Float) -> Color {
        if db > 18 { return GroovyTheme.destructive }
        if db > 10 { return .orange }
        return GroovyTheme.accent
    }

    private func pushParams() {
        onChanged([
            "comp_threshold": threshold,
            "comp_ratio": ratio,
            "comp_attack": attack,
            "comp_release": release,
            "comp_makeup": makeup,
            "comp_mix": mix,
            "lim_ceiling": ceiling,
            "comp_bypass": bypassed ? 1 : 0
        ])
    }
}

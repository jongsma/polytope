import SwiftUI

struct DynamicsPanel: View {
    @State var threshold: Double = -12
    @State var ratio: Double = 4
    @State var attack: Double = 3
    @State var release: Double = 0
    @State var makeup: Double = 0
    @State var mix: Double = 1.0
    @State var ceiling: Double
    @State var drive: Double = 0
    @State var bypassed: Bool = false
    @State private var grDb: Float = 0
    @State private var limiterGrDb: Float = 0

    let chain: MasterBusChain
    let onChanged: ([String: Double]) -> Void

    init(chain: MasterBusChain,
         defaultLimiterCeiling: Double = -0.3,
         onChanged: @escaping ([String: Double]) -> Void) {
        self.chain = chain
        self.onChanged = onChanged
        self._ceiling = State(initialValue: defaultLimiterCeiling)
    }

    private let meterTimer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private let ledCount = 12
    private let maxGR: Float = 24

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Button {
                bypassed.toggle()
                pushParams()
            } label: {
                Text("DYNAMICS")
                    .font(.mono(.callout, weight: .bold))
                    .foregroundStyle(bypassed ? Color.secondary.opacity(0.6) : .black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(
                        bypassed ? theme.crust : theme.accent))
            }
            .buttonStyle(.plain)
            .tooltip(bypassed ? "Enable dynamics" : "Bypass dynamics")

            if !bypassed {
                HStack(alignment: .top, spacing: 12) {
                    Text("COMP")
                        .font(.mono(.caption, weight: .semibold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                        .rotationEffect(.degrees(-90))
                        .fixedSize()
                        .frame(width: 14)

                    KnobView(label: "THRESH", value: $threshold,
                             range: -40...0, color: theme.accent, unit: "dB",
                             help: "Compressor threshold (dB)")
                    KnobView(label: "RATIO", value: $ratio,
                             range: 1...20, color: theme.accent, unit: ":1",
                             help: "Compressor ratio (1:N)")
                    KnobView(label: "ATTACK", value: $attack,
                             range: 0.1...30, color: theme.accent, unit: "ms",
                             help: "Compressor attack (ms)")
                    KnobView(label: "RELEASE", value: $release,
                             range: 0...1200, color: theme.accent, unit: "ms",
                             help: "Compressor release (ms; 0 = program-dependent auto)")
                    KnobView(label: "MAKEUP", value: $makeup,
                             range: 0...20, color: theme.accent, unit: "dB",
                             help: "Compressor makeup gain (dB)")
                    KnobView(label: "MIX", value: $mix,
                             range: 0...1, color: theme.accent, unit: "%", valueScale: 100,
                             help: "Compressor wet/dry mix (%)")

                    grMeter(value: grDb, maxDb: maxGR)

                    Divider()

                    Text("LIM")
                        .font(.mono(.caption, weight: .semibold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                        .rotationEffect(.degrees(-90))
                        .fixedSize()
                        .frame(width: 14)

                    KnobView(label: "DRIVE", value: $drive,
                             range: 0...12, color: theme.accent, unit: "dB",
                             help: "Limiter input drive (dB) -- push signal harder into the limiter")
                    KnobView(label: "CEILING", value: $ceiling,
                             range: -3...0, color: theme.accent, unit: "dB",
                             help: "Limiter output ceiling (dB)")

                    grMeter(value: limiterGrDb, maxDb: 12)
                }
            }
        }
        .fixedSize()
        .onReceive(meterTimer) { _ in
            grDb = chain.gainReductionDb
            limiterGrDb = chain.limiterGainReductionDb
        }
        .onChange(of: threshold) { pushParams() }
        .onChange(of: ratio) { pushParams() }
        .onChange(of: attack) { pushParams() }
        .onChange(of: release) { pushParams() }
        .onChange(of: makeup) { pushParams() }
        .onChange(of: mix) { pushParams() }
        .onChange(of: ceiling) { pushParams() }
        .onChange(of: drive) { pushParams() }
    }

    // GR meter: LEDs light from top down like an SSL GR needle.
    private func grMeter(value: Float, maxDb: Float) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 2) {
                ForEach(0..<ledCount, id: \.self) { i in
                    let ledDb = maxDb * Float(i + 1) / Float(ledCount)
                    let lit = value >= ledDb
                    RoundedRectangle(cornerRadius: 1)
                        .fill(lit ? ledColor(ledDb, maxDb: maxDb) : theme.crust)
                        .frame(width: 14, height: 3)
                }
            }
            Text("GR")
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
        .frame(width: 20)
    }

    private func ledColor(_ db: Float, maxDb: Float) -> Color {
        if db > maxDb * 0.75 { return theme.destructive }
        if db > maxDb * 0.42 { return .orange }
        return theme.accent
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
            "lim_drive": drive,
            "comp_bypass": bypassed ? 1 : 0
        ])
    }
}

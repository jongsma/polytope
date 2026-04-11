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

    let onChanged: ([String: Double]) -> Void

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
                // Compressor
                VStack(spacing: 4) {
                    Text("COMPRESSOR")
                        .font(GroovyTheme.mono(9, weight: .semibold))
                        .foregroundStyle(GroovyTheme.overlay0)
                    HStack(spacing: 12) {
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
        .onChange(of: threshold) { pushParams() }
        .onChange(of: ratio) { pushParams() }
        .onChange(of: attack) { pushParams() }
        .onChange(of: release) { pushParams() }
        .onChange(of: makeup) { pushParams() }
        .onChange(of: mix) { pushParams() }
        .onChange(of: ceiling) { pushParams() }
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

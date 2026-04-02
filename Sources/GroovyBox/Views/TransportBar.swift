import SwiftUI

struct TransportBar: View {
    @Bindable var pattern: Pattern
    let isPlaying: Bool
    let onPlayToggle: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text("GROOVY.SWIFT")
                .font(GroovyTheme.mono(20, weight: .heavy))
                .foregroundStyle(GroovyTheme.accent)
                .tracking(3)

            Spacer()

            // Groove selector
            Menu {
                ForEach(Array(Const.grooveStyles.keys.sorted()), id: \.self) { groove in
                    Button(groove) {
                        pattern.groove = groove
                        pattern.setGroove(groove)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("GRV")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                    Text(pattern.groove)
                        .font(GroovyTheme.mono(16, weight: .semibold))
                        .foregroundStyle(GroovyTheme.text)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(GroovyTheme.mantle)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .menuStyle(.borderlessButton)

            // BPM display
            HStack(spacing: 8) {
                Text("\(Int(pattern.bpm))")
                    .font(GroovyTheme.mono(36, weight: .light))
                    .foregroundStyle(GroovyTheme.hihat)
                Text("BPM")
                    .font(GroovyTheme.mono(12))
                    .foregroundStyle(GroovyTheme.overlay1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(GroovyTheme.mantle)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            // Play button
            Button(action: onPlayToggle) {
                Circle()
                    .fill(isPlaying ? GroovyTheme.destructive : GroovyTheme.bass)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(GroovyTheme.base)
                    }
            }
            .buttonStyle(.plain)

            // Randomize removed -- see TODO for controlled randomization plans
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

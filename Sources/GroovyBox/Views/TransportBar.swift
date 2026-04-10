import SwiftUI

struct TransportBar: View {
    @Bindable var patternView: PatternView
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    @Binding var masterVolume: Float
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onExport: (() -> Void)?

    var body: some View {
        HStack(spacing: 16) {
            Text("GROOVY.SWIFT")
                .font(GroovyTheme.mono(20, weight: .heavy))
                .foregroundStyle(GroovyTheme.accent)
                .tracking(3)

            Spacer()

            // Save/Open
            HStack(spacing: 4) {
                Button {
                    onSave?()
                } label: {
                    Text("SAVE")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(GroovyTheme.mantle)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save preset")

                Button {
                    onOpen?()
                } label: {
                    Text("OPEN")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(GroovyTheme.mantle)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open preset")

                Button {
                    onExport?()
                } label: {
                    Text("EXPORT")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(GroovyTheme.mantle)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Export pattern")
            }

            // Groove selector
            Menu {
                ForEach(Array(Const.grooveStyles.keys.sorted()), id: \.self) { groove in
                    Button(groove) {
                        patternView.setGroove(groove)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("GRV")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                    Text(patternView.groove)
                        .font(GroovyTheme.mono(16, weight: .semibold))
                        .foregroundStyle(GroovyTheme.text)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(GroovyTheme.mantle)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .menuStyle(.borderlessButton)

            // BPM control: drag up/down or click to type
            BPMControl(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            // Volume
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(GroovyTheme.overlay1)
                    .accessibilityHidden(true)
                Slider(value: $masterVolume, in: 0...1)
                    .frame(width: 80)
                    .tint(GroovyTheme.overlay1)
                    .accessibilityLabel("Master volume")
                    .accessibilityValue("\(Int(masterVolume * 100))%")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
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
            .accessibilityLabel(isPlaying ? "Stop" : "Play")

            // Randomize removed -- see TODO for controlled randomization plans
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

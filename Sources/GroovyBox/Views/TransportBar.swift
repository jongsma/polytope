import SwiftUI

struct TransportBar: View {
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    @Binding var masterVolume: Float
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onExport: (() -> Void)?
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 16) {
            Text("GROOVY.SWIFT")
                .font(.mono(20, weight: .heavy))
                .foregroundStyle(theme.accent)
                .tracking(3)

            Spacer()

            // Save/Open
            HStack(spacing: 4) {
                Button {
                    onSave?()
                } label: {
                    Text("SAVE")
                        .font(.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .liquidGlassBackground()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save preset")
                .keyboardShortcut("s", modifiers: .command)

                Button {
                    onOpen?()
                } label: {
                    Text("OPEN")
                        .font(.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .liquidGlassBackground()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open preset")
                .keyboardShortcut("o", modifiers: .command)

                Button {
                    onExport?()
                } label: {
                    Text("EXPORT")
                        .font(.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .liquidGlassBackground()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Export pattern")
                .keyboardShortcut("e", modifiers: .command)
            }

            Button {
                openWindow(id: "mixer")
            } label: {
                Text("MIXER")
                    .font(.mono(12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .liquidGlassBackground()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open mixer")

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
                        .font(.mono(14))
                        .foregroundStyle(.secondary)
                    Text(patternView.groove)
                        .font(.mono(16, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .liquidGlassBackground()
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .menuStyle(.borderlessButton)

            TapTempoButton(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            // BPM control: drag up/down or click to type
            BPMControl(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            // Volume + master meter
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $masterVolume, in: 0...1)
                    .frame(width: 80)
                    .tint(.secondary)
                    .accessibilityLabel("Master volume")
                    .accessibilityValue("\(Int(masterVolume * 100))%")

                MeterView(style: .stereo(
                    leftCurrentDb: engine.meterUiState.masterLeft.currentDb,
                    leftPeakHoldDb: engine.meterUiState.masterLeft.peakHoldDb,
                    rightCurrentDb: engine.meterUiState.masterRight.currentDb,
                    rightPeakHoldDb: engine.meterUiState.masterRight.peakHoldDb
                ))
                .frame(width: 8, height: 28)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .liquidGlassBackground()
            .clipShape(RoundedRectangle(cornerRadius: 8))

            // Play button
            Button(action: onPlayToggle) {
                Circle()
                    .fill(isPlaying ? theme.destructive : theme.bass)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.black)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
            .keyboardShortcut(.space, modifiers: [])

            // Randomize removed -- see TODO for controlled randomization plans
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

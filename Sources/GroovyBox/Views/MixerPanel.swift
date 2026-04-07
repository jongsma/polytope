import SwiftUI

struct MixerPanel: View {
    @Bindable var patternView: PatternView

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Const.tracks, id: \.self) { track in
                HStack(spacing: 12) {
                    Text(patternView.displayName(for: track))
                        .font(GroovyTheme.mono(14, weight: .bold))
                        .foregroundStyle(GroovyTheme.trackColor(track))
                        .frame(width: 60, alignment: .leading)

                    Slider(
                        value: Binding(
                            get: { Double(patternView.gain(for: track)) },
                            set: { patternView.setGain(track: track, gain: Float($0)) }
                        ),
                        in: 0...1.5
                    )
                    .tint(GroovyTheme.trackColor(track))
                    .accessibilityLabel("\(patternView.displayName(for: track)) volume")
                    .accessibilityValue(String(format: "%.0f%%", patternView.gain(for: track) / 1.5 * 100))

                    Text(String(format: "%.1f", patternView.gain(for: track)))
                        .font(GroovyTheme.mono(13))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .frame(width: 36)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
}

import SwiftUI

struct MixerPanel: View {
    @Bindable var pattern: Pattern

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Const.tracks, id: \.self) { track in
                HStack(spacing: 12) {
                    Text(Const.trackLabels[track] ?? track)
                        .font(GroovyTheme.mono(14, weight: .bold))
                        .foregroundStyle(GroovyTheme.trackColor(track))
                        .frame(width: 60, alignment: .leading)

                    Slider(
                        value: Binding(
                            get: { pattern.gains[track] ?? 1.0 },
                            set: { pattern.gains[track] = $0 }
                        ),
                        in: 0...1.5
                    )
                    .tint(GroovyTheme.trackColor(track))

                    Text(String(format: "%.1f", pattern.gains[track] ?? 1.0))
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

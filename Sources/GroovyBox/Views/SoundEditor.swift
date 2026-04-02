import SwiftUI

struct SoundEditor: View {
    @Bindable var pattern: Pattern
    let track: String

    private var trackColor: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if let params = pattern.params[track] {
                HStack(spacing: 24) {
                    ForEach(Array(params.keys.sorted()), id: \.self) { key in
                        KnobView(
                            label: key.replacingOccurrences(of: "_", with: " ").uppercased(),
                            value: Binding(
                                get: { pattern.params[track]?[key] ?? 0 },
                                set: { pattern.params[track]?[key] = $0 }
                            ),
                            range: pattern.paramRanges[track]?[key] ?? 0...1,
                            color: trackColor
                        )
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            } else {
                Text("Tap RAND to generate sounds")
                    .font(GroovyTheme.mono(14))
                    .foregroundStyle(GroovyTheme.overlay1)
                    .frame(maxWidth: .infinity)
                    .padding()
            }
        }
    }
}

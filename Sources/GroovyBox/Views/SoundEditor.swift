import SwiftUI

struct SoundEditor: View {
    @Bindable var patternView: PatternView
    let track: String
    var onParamsChanged: ((String, [String: Double]) -> Void)?

    private var trackColor: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if let params = patternView.params[track] {
                HStack(spacing: 24) {
                    ForEach(Array(params.keys.sorted()), id: \.self) { key in
                        KnobView(
                            label: key.replacingOccurrences(of: "_", with: " ").uppercased(),
                            value: Binding(
                                get: { patternView.params[track]?[key] ?? 0 },
                                set: { newValue in
                                    patternView.params[track]?[key] = newValue
                                    if let allParams = patternView.params[track] {
                                        onParamsChanged?(track, allParams)
                                    }
                                }
                            ),
                            range: patternView.paramRanges[track]?[key] ?? 0...1,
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

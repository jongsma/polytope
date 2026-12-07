import SwiftUI

/// The control bar's master volume and output meter. In full: a speaker
/// icon, an 80 pt slider and the meter. Collapsed (narrow windows): the
/// meter alone, as a button whose popover holds the slider; VoiceOver
/// still sets the volume on it (adjustable, 5 % steps). The volume is
/// also on the Mixer's master fader.
///
/// The body never reads `meterUiState`: it passes it to
/// `MasterOutputMeter`, so the 30 Hz meter poll redraws only the meter.
struct MasterVolumeControl: View {
    @Binding var volume: Float
    let meterUiState: MeterUiState
    let collapsed: Bool

    @State private var showsPopover = false

    init(volume: Binding<Float>, meterUiState: MeterUiState, collapsed: Bool) {
        _volume = volume
        self.meterUiState = meterUiState
        self.collapsed = collapsed
    }

    /// One VoiceOver increment or decrement: 5 %, clamped to 0...1.
    static func adjusted(_ volume: Float, increment: Bool) -> Float {
        min(max(volume + (increment ? 0.05 : -0.05), 0), 1)
    }

    private var percentText: String { "\(Int(volume * 100))%" }

    var body: some View {
        if collapsed {
            Button { showsPopover.toggle() } label: {
                meter
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .popover(isPresented: $showsPopover, arrowEdge: .bottom) {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.fill")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    slider
                    Text(percentText)
                        .font(.mono(.caption))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                .padding(10)
            }
            .accessibilityLabel("Master volume")
            .accessibilityValue(percentText)
            .accessibilityHint("Shows the volume slider")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: volume = Self.adjusted(volume, increment: true)
                case .decrement: volume = Self.adjusted(volume, increment: false)
                @unknown default: break
                }
            }
            .tooltip("Master volume \(percentText) and output meter (click for the slider)")
        } else {
            HStack(spacing: 6) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                slider
                meter
            }
            .tooltip("Master volume and output meter")
        }
    }

    private var slider: some View {
        Slider(value: $volume, in: 0...1)
            .frame(width: 80)
            .accessibilityLabel("Master volume")
            .accessibilityValue(percentText)
    }

    // Its own view: reading the meter here would rebuild the whole
    // toolbar 30 times a second while audio plays.
    private var meter: some View {
        MasterOutputMeter(meterUiState: meterUiState)
            .frame(width: 8, height: 18)
    }
}

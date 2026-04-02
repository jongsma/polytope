import SwiftUI

enum EditorTab: String, CaseIterable {
    case sound = "SOUND"
    case mix = "MIX"
    case reverb = "REV"
    case delay = "DLY"

    var color: Color {
        switch self {
        case .sound: return GroovyTheme.accent
        case .mix: return GroovyTheme.hihat
        case .reverb: return GroovyTheme.clap
        case .delay: return GroovyTheme.kick
        }
    }
}

struct EditorPanel: View {
    @Bindable var pattern: Pattern
    @Binding var selectedTrack: String
    @State private var activeTab: EditorTab = .sound
    @State private var showPitch = false

    var body: some View {
        VStack(spacing: 0) {
            // Drag handle
            RoundedRectangle(cornerRadius: 2)
                .fill(GroovyTheme.surface1)
                .frame(width: 40, height: 4)
                .padding(.top, 10)
                .padding(.bottom, 10)

            // Track selector + tab selector
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(Const.tracks, id: \.self) { track in
                        let label = shortLabel(track)
                        let color = GroovyTheme.trackColor(track)
                        let isActive = track == selectedTrack

                        Button {
                            selectedTrack = track
                            if track != "bass" { showPitch = false }
                        } label: {
                            Text(label)
                                .font(GroovyTheme.mono(13, weight: .bold))
                                .foregroundStyle(isActive ? GroovyTheme.base : color)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(isActive ? color : GroovyTheme.padInactive)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                HStack(spacing: 4) {
                    if selectedTrack == "bass" {
                        Button {
                            showPitch.toggle()
                        } label: {
                            Text("PITCH")
                                .font(GroovyTheme.mono(12, weight: .bold))
                                .foregroundStyle(showPitch ? GroovyTheme.base : GroovyTheme.surface1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(showPitch ? GroovyTheme.bass : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(EditorTab.allCases, id: \.self) { tab in
                        Button {
                            activeTab = tab
                            showPitch = false
                        } label: {
                            Text(tab.rawValue)
                                .font(GroovyTheme.mono(12, weight: .bold))
                                .foregroundStyle(
                                    activeTab == tab && !showPitch
                                    ? GroovyTheme.base
                                    : GroovyTheme.surface1
                                )
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(activeTab == tab && !showPitch
                                              ? GroovyTheme.trackColor(selectedTrack)
                                              : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            // Tab content
            if showPitch && selectedTrack == "bass" {
                BassPitchEditor(pattern: pattern)
                    .frame(height: 300)
            } else {
                switch activeTab {
                case .sound:
                    SoundEditor(pattern: pattern, track: selectedTrack)
                case .mix:
                    MixerPanel(pattern: pattern)
                case .reverb, .delay:
                    Text("\(activeTab.rawValue) -- coming soon")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                }
            }
        }
        .background(GroovyTheme.mantle)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func shortLabel(_ track: String) -> String {
        switch track {
        case "kick": return "KICK"
        case "snare": return "SNR"
        case "hihat": return "HH"
        case "openhat": return "OPN"
        case "clap": return "CLP"
        case "bass": return "BAS"
        default: return track.uppercased()
        }
    }
}

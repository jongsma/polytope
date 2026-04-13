import SwiftUI

enum EditorTab: String, CaseIterable {
    case sound = "SOUND"
    case mix = "MIX"
    case fx = "FX"

    var color: Color {
        switch self {
        case .sound: return GroovyTheme.accent
        case .mix: return GroovyTheme.hihat
        case .fx: return GroovyTheme.clap
        }
    }
}

struct EditorPanel: View {
    @Bindable var patternView: PatternView
    @Binding var selectedTrack: String
    let onParamsChanged: (String, [String: Double]) -> Void
    var onEngineChanged: ((String, any SynthEngine) -> Void)?
    var onFXChanged: ((Int, FXState) -> Void)?
    var onMasterFXChanged: ((FXState) -> Void)?
    var onDynamicsChanged: (([String: Double]) -> Void)?
    var onDelayChanged: ((Int, Int, [String: Double]) -> Void)?
    var onReverbChanged: ((Int, Int, [String: Double]) -> Void)?
    var onAnalogChanged: (([String: Double]) -> Void)?
    var masterBusChain: MasterBusChain?
    var onClose: (() -> Void)?
    @State private var activeTab: EditorTab = .sound
    @State private var showPitch = false
    @State private var showAlgorithm = false

    private var currentAlgorithmName: String {
        patternView.rhythmMode(for: selectedTrack).name
    }

    var body: some View {
        VStack(spacing: 0) {
            // Drag handle + close button
            HStack {
                Spacer()
                RoundedRectangle(cornerRadius: 2)
                    .fill(GroovyTheme.surface1)
                    .frame(width: 40, height: 4)
                Spacer()
                if let onClose = onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(GroovyTheme.mono(14, weight: .bold))
                            .foregroundStyle(GroovyTheme.overlay1)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close editor")
                    .padding(.trailing, 16)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 6)

            // Track selector + tab selector
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(Const.tracks, id: \.self) { track in
                        let label = patternView.displayName(for: track)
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
                            showAlgorithm = false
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

                    // Algorithm tab (dynamic name)
                    Button {
                        showAlgorithm.toggle()
                        showPitch = false
                    } label: {
                        Text(currentAlgorithmName.uppercased())
                            .font(GroovyTheme.mono(12, weight: .bold))
                            .foregroundStyle(showAlgorithm ? GroovyTheme.base : GroovyTheme.surface1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(showAlgorithm
                                          ? GroovyTheme.trackColor(selectedTrack)
                                          : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)

                    ForEach(EditorTab.allCases, id: \.self) { tab in
                        Button {
                            activeTab = tab
                            showPitch = false
                            showAlgorithm = false
                        } label: {
                            Text(tab.rawValue)
                                .font(GroovyTheme.mono(12, weight: .bold))
                                .foregroundStyle(
                                    activeTab == tab && !showPitch && !showAlgorithm
                                    ? GroovyTheme.base
                                    : GroovyTheme.surface1
                                )
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(activeTab == tab && !showPitch && !showAlgorithm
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

            // Algorithm picker (always visible)
            AlgorithmPicker(
                selectedTrack: selectedTrack,
                patternView: patternView,
                trackColor: GroovyTheme.trackColor(selectedTrack)
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 8)

            // Step rows for selected track
            editorStepRows
                .padding(.horizontal, 24)
                .padding(.bottom, 8)

            // Tab content
            if showPitch && selectedTrack == "bass" {
                BassPitchEditor(patternView: patternView)
                    .frame(height: 300)
            } else if showAlgorithm {
                algorithmControlsView
            } else {
                switch activeTab {
                case .sound:
                    SoundEditor(
                        patternView: patternView,
                        track: selectedTrack,
                        onParamsChanged: onParamsChanged,
                        onEngineChanged: onEngineChanged
                    )
                case .mix:
                    MixerPanel(patternView: patternView)
                case .fx:
                    FXPanel(
                        track: selectedTrack,
                        trackIndex: Const.tracks.firstIndex(of: selectedTrack) ?? 0,
                        patternView: patternView,
                        onFXChanged: onFXChanged ?? { _, _ in },
                        onMasterFXChanged: onMasterFXChanged ?? { _ in },
                        onDynamicsChanged: onDynamicsChanged ?? { _ in },
                        onDelayChanged: onDelayChanged ?? { _, _, _ in },
                        onReverbChanged: onReverbChanged ?? { _, _, _ in },
                        onAnalogChanged: onAnalogChanged ?? { _ in },
                        masterBusChain: masterBusChain ?? MasterBusChain()
                    )
                }
            }
        }
        .background(GroovyTheme.mantle)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var algorithmControlsView: some View {
        let color = GroovyTheme.trackColor(selectedTrack)
        switch patternView.rhythmMode(for: selectedTrack) {
        case .manual:
            ManualControls(track: selectedTrack, patternView: patternView, color: color)
        case .euclidean:
            EuclideanControls(track: selectedTrack, patternView: patternView, color: color)
        case .aksak:
            AksakControls(track: selectedTrack, patternView: patternView, color: color)
        case .polyrhythm:
            PolyrhythmControls(track: selectedTrack, patternView: patternView, color: color)
        case .phase:
            PhaseControls(track: selectedTrack, patternView: patternView, color: color)
        case .golomb:
            GolombControls(track: selectedTrack, patternView: patternView, color: color)
        case .drunk:
            DrunkControls(track: selectedTrack, patternView: patternView, color: color)
        case .fibonacci:
            FibonacciControls(track: selectedTrack, patternView: patternView, color: color)
        case .cellular:
            CellularControls(track: selectedTrack, patternView: patternView, color: color)
        }
    }

    @ViewBuilder
    private var editorStepRows: some View {
        let color = GroovyTheme.trackColor(selectedTrack)
        let mode = patternView.rhythmMode(for: selectedTrack)
        let isManual = { if case .manual = mode { return true } else { return false } }()

        VStack(spacing: 4) {
            if mode.isMultiStem, let stemA = patternView.stemA(for: selectedTrack),
               let stemB = patternView.stemB(for: selectedTrack) {
                // Multi-stem: show SOURCE, SHIFTED/STEM B, RESULT
                let sourceLabel: String = {
                    if case .phase = mode { return "SOURCE" } else { return "STEM A" }
                }()
                let shiftedLabel: String = {
                    if case .phase(let gen) = mode { return "+\(gen.offset) SHIFT" } else { return "STEM B" }
                }()

                let sourceEditable = { if case .phase = mode { return true } else { return false } }()
                editorStepRow(label: sourceLabel, steps: stemA, color: color,
                              opacity: 1.0, editable: sourceEditable)
                editorStepRow(label: shiftedLabel, steps: stemB, color: color,
                              opacity: 0.5, editable: false)
                editorStepRow(label: "RESULT", steps: patternView.steps(for: selectedTrack),
                              color: color, opacity: 0.6, editable: false)
            } else {
                // Single-stem: one row, editable in manual mode
                editorStepRow(
                    label: shortLabel(selectedTrack),
                    steps: patternView.steps(for: selectedTrack),
                    color: color, opacity: 1.0, editable: isManual
                )
            }
        }
    }

    private func editorStepRow(label: String, steps: [Bool], color: Color,
                               opacity: Double, editable: Bool) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(GroovyTheme.mono(9, weight: .bold))
                .foregroundStyle(GroovyTheme.overlay1.opacity(opacity))
                .frame(width: 56, alignment: .trailing)

            ForEach(0..<min(steps.count, Const.steps), id: \.self) { step in
                let isOn = steps[step]
                Button {
                    if editable {
                        let mode = patternView.rhythmMode(for: selectedTrack)
                        if case .phase = mode {
                            patternView.togglePhaseSource(track: selectedTrack, step: step)
                        } else {
                            patternView.toggleStep(track: selectedTrack, step: step)
                        }
                    }
                } label: {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isOn
                              ? color.opacity(0.4 * opacity + 0.6 * opacity)
                              : GroovyTheme.padInactive.opacity(0.5 + 0.5 * opacity))
                        .frame(height: 20)
                }
                .buttonStyle(.plain)
                .disabled(!editable)
            }
        }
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

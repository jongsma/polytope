import SwiftUI

struct TrackRow: View {
    let track: String
    let patternView: PatternView
    let isSelected: Bool
    let currentStep: Int
    let onSelect: () -> Void
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (Int) -> Void

    @Environment(\.theme) private var theme
    @State private var showIdentity = false

    @ScaledMetric private var pillWidth: CGFloat = 68

    private var trackColor: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }
    private var label: String { patternView.displayName(for: track) }

    private var algorithmBadge: String? {
        let mode = patternView.rhythmMode(for: track)
        if case .manual = mode { return nil }
        return mode.name
    }

    private var stemASteps: [Bool]? { patternView.stemA(for: track) }
    private var stemBSteps: [Bool]? { patternView.stemB(for: track) }

    /// True when the track sends nothing to the master bus -- muted, or
    /// at least one other track is soloed and this one isn't. Step cells
    /// dim to make the silenced state obvious at a glance without having
    /// to open the mixer.
    private var isSilenced: Bool {
        if patternView.isMuted(track: track) { return true }
        if patternView.anyTrackSoloed && !patternView.isSoloed(track: track) {
            return true
        }
        return false
    }

    var body: some View {
        HStack(spacing: 8) {
            // Choke group chip (or an empty slot of the same width).
            ChokeChip(group: patternView.chokeGroup(for: track))

            Button(action: onSelect) {
                VStack(spacing: 2) {
                    Text(label)
                        .font(.mono(.headline, weight: .bold))
                        .foregroundStyle(isSelected ? .black : trackColor)
                    if let badge = algorithmBadge {
                        Text(badge)
                            .font(.mono(.caption2, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.black.opacity(0.7) : Color.secondary.opacity(0.6))
                    }
                }
                .frame(width: pillWidth)
                .frame(maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isSelected ? trackColor : Color.clear)
                )
                .bypassedLook(
                    patternView.isFXBypassed(.track(track)),
                    mark: .track,
                    accessibilityLabel: FXBypassText.balloonLabel(.track(track), displayName: label))
            }
            .buttonStyle(.plain)
            .tooltip("\(label) -- click to select, double-click or right-click to edit identity")
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                showIdentity = true
            })
            .contextMenu {
                Button("Edit Track...") {
                    showIdentity = true
                }
            }
            .popover(isPresented: $showIdentity, arrowEdge: .bottom) {
                TrackIdentityPopover(
                    patternView: patternView,
                    track: track,
                    isPresented: $showIdentity
                )
            }

            // Mute / Solo chips. Same recipe as the mixer's ChannelStrip,
            // so the M/S state is visible and toggleable from the grid
            // too. Stacked vertically to keep the column narrow.
            VStack(spacing: 2) {
                muteSoloChip(label: "M",
                             active: patternView.isMuted(track: track),
                             activeFill: theme.destructive,
                             accessibilityLabel: "Mute \(label)") {
                    patternView.toggleMuted(track: track)
                }
                muteSoloChip(label: "S",
                             active: patternView.isSoloed(track: track),
                             activeFill: .yellow,
                             accessibilityLabel: "Solo \(label)") {
                    patternView.toggleSoloed(track: track)
                }
            }

            HStack(spacing: 4) {
                ForEach(0..<Const.steps, id: \.self) { step in
                    let isActive = patternView.isStepActive(track: track, step: step)
                    let velocity = patternView.velocity(track: track, step: step)
                    let stemAOn = stemASteps.map { step < $0.count && $0[step] } ?? false
                    let stemBOn = stemBSteps.map { step < $0.count && $0[step] } ?? false
                    let isMultiStem = stemASteps != nil

                    MultiStepCell(
                        isActive: isActive,
                        velocity: velocity,
                        isCurrent: step == currentStep,
                        isBeat: step % 4 == 0,
                        color: trackColor,
                        isMultiStem: isMultiStem,
                        stemAOn: stemAOn,
                        stemBOn: stemBOn,
                        isCursor: isSelected && step == cursorStep,
                        cursorVisible: cursorVisible,
                        cursorColor: theme.accent,
                        accessibilityText: "\(label) step \(step + 1), \(isActive ? "on" : "off")",
                        onActivate: {
                            patternView.toggleCell(track: track, step: step)
                            onCellClick(step)
                        }
                    )
                }
            }
            .contentShape(Rectangle())
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: CellAreaFramesKey.self,
                        value: [track: geo.frame(in: .named(SequencerGrid.coordinateSpaceName))]
                    )
                }
            )
            .opacity(isSilenced ? 0.4 : 1)
        }
        .padding(.horizontal, 24)
    }

    private func muteSoloChip(
        label: String,
        active: Bool,
        activeFill: Color,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.mono(.footnote, weight: .bold))
                .foregroundStyle(active ? .black : Color.secondary)
                .frame(width: 22, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(active ? activeFill : Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(active ? .isSelected : [])
        .tooltip(accessibilityLabel)
    }
}

struct MultiStepCell: View {
    let isActive: Bool
    let velocity: Double
    let isCurrent: Bool
    let isBeat: Bool
    let color: Color
    let isMultiStem: Bool
    let stemAOn: Bool
    let stemBOn: Bool
    let isCursor: Bool
    let cursorVisible: Bool
    let cursorColor: Color
    /// VoiceOver label, e.g. "KICK step 5, on".
    let accessibilityText: String
    /// VoiceOver activate. Pointer input is handled by the grid's brush
    /// gesture (`SequencerGrid`), not by the cell.
    let onActivate: () -> Void

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(fillColor)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(borderColor, lineWidth: borderWidth)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        isCursor && cursorVisible ? cursorColor : Color.clear,
                        lineWidth: 1.5
                    )
            )
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onActivate() }
    }

    private var fillColor: Color {
        if !isActive {
            return isBeat
                ? Color.primary.opacity(0.16)
                : Color.primary.opacity(0.08)
        }
        if isMultiStem {
            if stemAOn && stemBOn {
                return color.opacity(0.5 + velocity * 0.5)
            } else if stemBOn {
                return color.opacity(0.25 + velocity * 0.3)
            }
        }
        return color.opacity(0.4 + velocity * 0.6)
    }

    private var borderColor: Color {
        if isCurrent {
            return Color.primary.opacity(0.5)
        }
        if isMultiStem && isActive && stemAOn && stemBOn {
            return Color.white.opacity(0.3)
        }
        if isMultiStem && isActive && stemBOn && !stemAOn {
            return color.opacity(0.5)
        }
        return Color.clear
    }

    private var borderWidth: CGFloat {
        if isCurrent { return 2.5 }
        if isMultiStem && isActive { return 1.5 }
        return 0
    }
}

/// Each row's cell-area frame in the grid's coordinate space, keyed by
/// track name. `SequencerGrid` builds its `GridHitTester` from these.
struct CellAreaFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

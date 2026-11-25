import SwiftUI

/// A track's reset choice as the TRACK tab shows it: loop at its own
/// length, or restart with the longest track (`TrackState.resetAtMaster`).
enum TrackResetChoice: CaseIterable {
    case keepRunning
    case resetAtMaster

    init(resetsAtMaster: Bool) {
        self = resetsAtMaster ? .resetAtMaster : .keepRunning
    }

    var resetsAtMaster: Bool { self == .resetAtMaster }

    var title: String {
        switch self {
        case .keepRunning: return "KEEP RUNNING"
        case .resetAtMaster: return "RESET AT MASTER"
        }
    }

    var tooltip: String {
        switch self {
        case .keepRunning: return "Loop at this track's own length"
        case .resetAtMaster: return "Restart at step 1 each time the longest track wraps"
        }
    }
}

/// The MONO pill's texts (`TrackPanel.monoToggle`).
enum TrackMonoText {
    static let title = "MONO"
    static let tooltip = "A new hit cuts this track's previous hit"
    static let accessibilityLabel = "Mono"

    static func accessibilityValue(isOn: Bool) -> String {
        isOn ? "On" : "Off"
    }
}

/// The TRACK editor tab: the selected track's own settings -- LENGTH,
/// the reset choice, CHOKE with the MONO pill beside it, and the VELOCITY
/// of held steps -- in one section row (`UI_GUIDELINES.md`
/// "Section row"). Nothing here is an LFO target, so the panel is
/// `.notMappable()`.
struct TrackPanel: View {
    let patternView: PatternView
    let track: String

    @Environment(\.theme) private var theme
    @ScaledMetric private var pillHorizontalPadding: CGFloat = 12
    @ScaledMetric private var pulldownHorizontalPadding: CGFloat = 16
    @ScaledMetric private var pulldownVerticalPadding: CGFloat = 8
    /// Undo key of the VELOCITY knob drag in progress: one drag is one
    /// undo step. Cleared whenever the held steps change, so a drag that
    /// was cancelled (no `onEnded`) cannot fold later edits into its step.
    @State private var velocityKnobKey: String?

    init(patternView: PatternView, track: String) {
        self.patternView = patternView
        self.track = track
    }

    /// The VELOCITY knob's value readout: `--` with nothing held.
    static func velocityDisplay(_ units: Int?) -> String {
        units.map { "\($0)" } ?? "--"
    }

    /// What VoiceOver reads as the VELOCITY knob's value.
    static func velocityAccessibilityValue(_ units: Int?) -> String {
        units.map { "\($0)" } ?? "No steps held"
    }

    /// The whole velocity units (1...127) a VELOCITY knob position writes.
    static func velocityUnits(_ knob: Double) -> Int {
        min(max(Int(knob.rounded()), 1), Velocity.maxUnits)
    }

    /// The whole-number length a LENGTH knob position writes (R18).
    static func lengthValue(_ knob: Double) -> Int {
        min(max(Int(knob.rounded()), 1), Const.maxSteps)
    }

    private var color: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            lengthSection
            Divider()
            resetSection
            Divider()
            HStack(spacing: 8) {
                chokeMenu
                monoToggle
            }
            Divider()
            velocitySection
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .notMappable()
        .onChange(of: patternView.heldSteps) { _, _ in
            velocityKnobKey = nil
        }
    }

    // MARK: - VELOCITY

    /// Units of the first held step on this track, nil when none is held.
    private var heldUnits: Int? {
        guard patternView.heldSteps?.track == track else { return nil }
        return patternView.heldVelocityUnits()
    }

    /// Sets every held step (absolute, like an Elektron with several trigs
    /// held); greyed out with nothing held.
    private var velocitySection: some View {
        let units = heldUnits
        return KnobView(
            label: "VELOCITY",
            displayLabel: Self.velocityDisplay(units),
            value: Binding(
                get: { Double(heldUnits ?? Velocity.maxUnits) },
                set: { knob in
                    guard let held = patternView.heldSteps, held.track == track else { return }
                    patternView.setVelocity(track: track, steps: held.steps,
                                            units: Self.velocityUnits(knob),
                                            gestureKey: velocityKnobKey)
                }),
            range: 1...Double(Velocity.maxUnits),
            color: color,
            detents: Velocity.maxUnits,
            help: "Velocity of the held steps (1-127). Shift-click steps that are on to hold them",
            accessibilityUsesDisplayLabel: true,
            accessibilityLabelOverride: "Velocity of held steps",
            accessibilityValueOverride: Self.velocityAccessibilityValue(units),
            resetValue: Double(Velocity.defaultUnits),
            onEditingChanged: { editing in
                velocityKnobKey = editing ? "stroke-velocity-\(UUID())" : nil
            })
        .fixedSize()
        .disabled(units == nil)
        .opacity(units == nil ? 0.4 : 1)
    }

    // MARK: - LENGTH

    private var lengthSection: some View {
        let length = patternView.length(for: track)
        return KnobView(
            label: "LENGTH",
            displayLabel: "\(length)",
            value: Binding(
                get: { Double(patternView.length(for: track)) },
                set: { patternView.setLength(Self.lengthValue($0), for: track) }),
            range: 1...Double(Const.maxSteps),
            color: color,
            detents: Const.maxSteps,
            help: "Steps this track plays before it loops (1-\(Const.maxSteps))",
            accessibilityUsesDisplayLabel: true,
            accessibilityLabelOverride: "Track length in steps",
            resetValue: Double(patternView.defaultTrackLength))
        .fixedSize()
    }

    // MARK: - Reset choice

    private var resetSection: some View {
        let current = TrackResetChoice(resetsAtMaster: patternView.resetsAtMaster(track))
        return HStack(spacing: 6) {
            ForEach(TrackResetChoice.allCases, id: \.self) { choice in
                let isActive = choice == current
                Button {
                    patternView.setResetsAtMaster(choice.resetsAtMaster, for: track)
                } label: {
                    Text(choice.title)
                        .font(.mono(.callout, weight: .bold))
                        .foregroundStyle(isActive ? .black : Color.secondary)
                        .padding(.horizontal, pillHorizontalPadding)
                        .padding(.vertical, pulldownVerticalPadding)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isActive ? color : Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isActive ? .isSelected : [])
                .tooltip(choice.tooltip)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Track reset")
    }

    // MARK: - CHOKE

    /// The track's choke group: None, 1, 2 or 3 (moved here from the
    /// pulldown row above the RHYTHM panel).
    private var chokeMenu: some View {
        let current = patternView.chokeGroup(for: track)
        return Menu {
            ForEach(0...ChokeGroups.count, id: \.self) { group in
                Button {
                    patternView.setChokeGroup(group, for: track)
                } label: {
                    Label {
                        Text(ChokeChipText.menuTitle(group: group))
                    } icon: {
                        if group == current {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text("CHOKE")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                Text(ChokeChipText.menuTitle(group: current))
                    .font(.mono(.subheadline, weight: .bold))
                    .foregroundStyle(Color.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary.opacity(0.6))
            }
            .padding(.horizontal, pulldownHorizontalPadding)
            .padding(.vertical, pulldownVerticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(0.08))
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Choke group")
        .tooltip("Sounds in the same choke group cut each other off")
    }

    // MARK: - MONO

    /// MONO: a new hit cuts this track's previous hit (`TrackState.mono`).
    /// A pill like the reset pills, in the track colour when on.
    private var monoToggle: some View {
        let isOn = patternView.isMono(track)
        return Button {
            patternView.setMono(!isOn, for: track)
        } label: {
            Text(TrackMonoText.title)
                .font(.mono(.callout, weight: .bold))
                .foregroundStyle(isOn ? .black : Color.secondary)
                .padding(.horizontal, pillHorizontalPadding)
                .padding(.vertical, pulldownVerticalPadding)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isOn ? color : Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(TrackMonoText.accessibilityLabel)
        .accessibilityValue(TrackMonoText.accessibilityValue(isOn: isOn))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .tooltip(TrackMonoText.tooltip)
    }
}

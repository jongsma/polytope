import SwiftUI

struct TrackRow: View {
    let track: String
    let patternView: PatternView
    let isSelected: Bool
    /// The page every row shows; cell `column` is step
    /// `paging.absoluteStep(column:)`.
    let paging: GridPaging
    /// The step this row plays now (`PatternView.trackStep`), -1 when
    /// stopped. Each row wraps at its own length.
    let playingStep: Int
    let onSelect: () -> Void
    /// Cursor column on the visible page.
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (Int) -> Void
    /// The step being velocity-dragged on this row (absolute), nil otherwise.
    let draggedStep: Int?
    /// After the VoiceOver "Hold for velocity" action: select the track
    /// and open the editor on the VELOCITY knob.
    let onHoldSteps: () -> Void
    /// The envelopes this track's hits trigger (nil: none), shown as a tag
    /// on the name pill (ruling 19).
    var envelopeTag: EnvelopeTriggerTag? = nil
    /// Opens the routing window on envelope n (0-based).
    var onOpenEnvelope: (Int) -> Void = { _ in }
    /// Hit picking (ruling 15): the selected steps of this track for the
    /// envelope being picked, nil when not picking. While set, the header
    /// controls are disabled, non-hits dim and selected hits carry a ring.
    var hitPicking: Set<Int>? = nil
    /// The envelope being picked (0-based), for VoiceOver.
    var pickingEnvelope: Int = 0
    /// VoiceOver activate while picking: toggle the step's selection.
    var onToggleHit: (Int) -> Void = { _ in }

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
                .disabled(hitPicking != nil)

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
            // Trigger tag: on the pill's top-leading corner, mirroring the
            // FX-bypass balloon (top-trailing). The name and the rhythm
            // badge are centred, the badge below the name, so that corner is
            // free on every row; no column is added. After the double-click,
            // context menu and popover, so a click on the tag only opens
            // the envelope.
            .overlay(alignment: .topLeading) {
                if let envelopeTag {
                    EnvelopeTriggerTagView(tag: envelopeTag, color: trackColor, onOpen: onOpenEnvelope)
                        .offset(x: -6, y: -6)
                }
            }
            .disabled(hitPicking != nil)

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
            .disabled(hitPicking != nil)

            HStack(spacing: 4) {
                let length = patternView.length(for: track)
                let held = patternView.heldSteps
                let heldHere = held?.track == track ? held?.steps ?? [] : []
                ForEach(0..<GridPaging.pageSize, id: \.self) { column in
                    let step = paging.absoluteStep(column: column)
                    if paging.isPastEnd(column: column, length: length) {
                        PastEndCell(
                            isBeat: column % 4 == 0,
                            showsCursor: isSelected && column == cursorStep && cursorVisible,
                            cursorColor: theme.accent,
                            accessibilityText: "\(label) step \(step + 1), past the end")
                        .opacity(hitPicking != nil ? 0.25 : 1)
                    } else {
                        let isActive = patternView.isStepActive(track: track, step: step)
                        let velocity = patternView.velocity(track: track, step: step)
                        let stemAOn = stemASteps.map { step < $0.count && $0[step] } ?? false
                        let stemBOn = stemBSteps.map { step < $0.count && $0[step] } ?? false
                        let isMultiStem = stemASteps != nil
                        let isHeld = heldHere.contains(step)
                        // The value shows only while a step is held or dragged.
                        let readout = isHeld || step == draggedStep
                            ? Velocity.units(Float(velocity)) : nil
                        let picked = hitPicking?.contains(step) ?? false
                        let a11y = MultiStepCell.accessibilityText(
                            label: label, step: step, isActive: isActive, isHeld: isHeld,
                            readout: readout) + (picked ? ", triggers ENV \(pickingEnvelope + 1)" : "")

                        MultiStepCell(
                            isActive: isActive,
                            velocity: velocity,
                            isCurrent: step == playingStep,
                            isBeat: column % 4 == 0,
                            color: trackColor,
                            isMultiStem: isMultiStem,
                            stemAOn: stemAOn,
                            stemBOn: stemBOn,
                            isCursor: isSelected && column == cursorStep,
                            cursorVisible: cursorVisible,
                            cursorColor: theme.accent,
                            isHeld: isHeld,
                            readout: readout,
                            accessibilityText: a11y,
                            onActivate: {
                                if hitPicking != nil {
                                    onToggleHit(step)
                                } else {
                                    patternView.toggleCell(track: track, step: step)
                                    onCellClick(column)
                                }
                            },
                            onHold: {
                                // No velocity hold while picking hits.
                                guard hitPicking == nil else { return }
                                if patternView.toggleHeld(track: track, step: step) {
                                    onHoldSteps()
                                }
                            },
                            offersHold: hitPicking == nil
                        )
                        // Hit picking: non-hits dim, selected hits ring in the
                        // accent over a black outline, so the ring shows on a
                        // cell of the same colour.
                        .opacity(hitPicking != nil && !isActive ? 0.25 : 1)
                        .overlay {
                            if picked {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(Color.black, lineWidth: 3.5)
                                    RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(theme.accent, lineWidth: 2)
                                }
                                .padding(-2)
                                .allowsHitTesting(false)
                            }
                        }
                    }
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
    /// Held for the VELOCITY knob: an outer ring in the track colour.
    let isHeld: Bool
    /// Velocity units (1...127) shown on the cell while it is held or
    /// velocity-dragged; nil otherwise, so the grid stays uncluttered.
    let readout: Int?
    /// VoiceOver label, e.g. "KICK step 5, on" (`accessibilityText(...)`).
    let accessibilityText: String
    /// VoiceOver activate. Pointer input is handled by the grid's brush
    /// gesture (`SequencerGrid`), not by the cell.
    let onActivate: () -> Void
    /// VoiceOver "Hold for velocity": toggle the step in the held set.
    let onHold: () -> Void
    /// False hides the Hold action (while picking envelope hits).
    var offersHold: Bool = true

    /// Name of the VoiceOver action that holds a step for the VELOCITY knob.
    static let holdActionName = "Hold for velocity"

    /// Only steps that are on (play a hit) can be held.
    static func offersHoldAction(isActive: Bool) -> Bool { isActive }

    /// "KICK step 5, on"; a held step adds "held", a held or dragged
    /// step its velocity: "KICK step 5, on, held, velocity 96". `step` is
    /// 0-based.
    static func accessibilityText(label: String, step: Int, isActive: Bool,
                                  isHeld: Bool, readout: Int?) -> String {
        var text = "\(label) step \(step + 1), \(isActive ? "on" : "off")"
        if isHeld { text += ", held" }
        if let readout { text += ", velocity \(readout)" }
        return text
    }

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
            // Held ring: 2 pt outside the cell, so it reads against a
            // bright fill and the background, and rings on neighbouring
            // cells (spacing 4) never touch.
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isHeld ? color : Color.clear, lineWidth: 1.5)
                    .padding(-2)
            )
            .overlay {
                if let readout {
                    Text("\(readout)")
                        .font(.mono(.caption, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.regularMaterial, in: Capsule())
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onActivate() }
            .accessibilityActions {
                if offersHold && Self.offersHoldAction(isActive: isActive) {
                    Button(Self.holdActionName) { onHold() }
                }
            }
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

/// A cell past its track's end (R16): an empty cell under the FX-bypass
/// stripes, standard weight, in neutral `Color.primary`. Not editable: no
/// hover, no balloon, no accessibility action, and the brush skips it
/// (the model rejects past-end steps). The keyboard cursor still shows
/// on it, so the user sees where it is; Return there does nothing.
struct PastEndCell: View {
    let isBeat: Bool
    let showsCursor: Bool
    let cursorColor: Color
    /// VoiceOver label, e.g. "KICK step 9, past the end".
    let accessibilityText: String

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(isBeat ? Color.primary.opacity(0.16) : Color.primary.opacity(0.08))
            .pastEndStripes(cornerRadius: 8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(showsCursor ? cursorColor : Color.clear, lineWidth: 1.5)
            )
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(accessibilityText)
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

import SwiftUI

enum EditorTab: String, CaseIterable {
    /// The selected track's own settings: LENGTH, reset choice, CHOKE (R17).
    /// First case; drawn as its own button before PITCH and RHYTHM.
    case track = "TRACK"
    case sound = "SOUND"
    case fx = "FX"

    /// SOUND and FX: the tabs the trailing `ForEach` draws after RHYTHM.
    static var trailingTabs: [EditorTab] { allCases.filter { $0 != .track } }

    /// The tab shown when LFO assign mode starts. Sound and FX both hold
    /// targets, so the open tab stays; the TRACK tab, the pitch editor and
    /// the rhythm-algorithm view hold none, so they give way to Sound.
    static func onAssignStart(current: EditorTab, showingPitch: Bool, showingAlgorithm: Bool) -> EditorTab {
        showingPitch || showingAlgorithm || current == .track ? .sound : current
    }

    /// The tab a click on a trigger cell in envelope assign mode opens
    /// (0.9.1 addendum 3): the track's Sound knobs, ready to bind.
    static let onTriggerCellClick: EditorTab = .sound
}

struct EditorPanel: View {
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    @Binding var selectedTrack: String
    let onParamsChanged: (String, [String: Double]) -> Void
    var onEngineChanged: ((String, any SynthEngine) -> Void)?
    var onFXChanged: ((Int, FXControls) -> Void)?
    var onMasterFXChanged: ((FXControls) -> Void)?
    var onDynamicsChanged: (([String: Double]) -> Void)?
    var onDelayChanged: ((Int, Int, [String: Double]) -> Void)?
    var onReverbChanged: ((Int, Int, [String: Double]) -> Void)?
    var onAnalogChanged: (([String: Double]) -> Void)?
    var masterBusChain: MasterBusChain?
    var onClose: (() -> Void)?
    @State private var activeTab: EditorTab = .sound
    @State private var showPitch = false
    @State private var showAlgorithm = false
    /// FX showing MASTER: owned here so the "?" can open the master bus.
    @State private var fxShowsMaster = false
    @Environment(\.theme) private var theme
    @Environment(\.preferences) private var preferences

    @ScaledMetric private var pulldownHorizontalPadding: CGFloat = 16
    @ScaledMetric private var pulldownVerticalPadding: CGFloat = 8

    private var currentAlgorithmName: String {
        patternView.rhythmMode(for: selectedTrack).name
    }

    /// True when the selected track's rhythm mode depends on the mini step
    /// lane for clarity. Three categories:
    ///   - `phase` / `polyrhythm` (multi-stem): always show -- the source /
    ///     shifted / result (or stem A / B / result) visualisation has no
    ///     other home in the UI.
    ///   - `manual`: editing surface that duplicates the main grid; default
    ///     visible, but the user can hide it via the preferences override.
    ///   - Algorithmic modes (euclidean, aksak, drunk, etc.): never show
    ///     the lane -- the algorithm controls are the source of truth and
    ///     the read-only output preview just adds vertical clutter.
    private var showStepLane: Bool {
        let mode = patternView.rhythmMode(for: selectedTrack)
        if mode.isMultiStem { return true }
        if case .manual = mode { return !preferences.hideMiniStepLane }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            // Drag handle + close button
            HStack {
                Spacer()
                RoundedRectangle(cornerRadius: 2)
                    .fill(theme.mantle)
                    .frame(width: 40, height: 4)
                Spacer()
                if let onClose = onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.mono(.headline, weight: .bold))
                            .foregroundStyle(Color.secondary.opacity(0.6))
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
                        let color = theme.trackColor(track, custom: patternView.customColor(for: track))
                        let isActive = track == selectedTrack

                        Button {
                            selectedTrack = track
                            // Auto-dismiss pitch view when the new track's
                            // engine isn't tonal (no notes to edit there).
                            if !patternView.isTonalEngine(for: track) {
                                showPitch = false
                            }
                        } label: {
                            Text(label)
                                .font(.mono(.subheadline, weight: .bold))
                                .foregroundStyle(isActive ? .black : color)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(isActive ? color : Color.primary.opacity(0.08))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    // TRACK tab: the track's own settings (LENGTH, reset,
                    // CHOKE). First in the row; exclusive with RHYTHM, so
                    // the algorithm controls reload their N after a
                    // LENGTH change. No LFO targets, so not mappable.
                    tabButton(EditorTab.track)
                        .notMappable()

                    // PITCH tab visible whenever the selected track runs a
                    // tonal engine. The pitch editor reads/writes the
                    // track's per-step `notes` array so any tonal engine
                    // (KarplusStrong on bass, FM2Op on kick, etc.) gets
                    // pitch control.
                    if patternView.isTonalEngine(for: selectedTrack) {
                        Button {
                            showPitch = true
                            showAlgorithm = false
                        } label: {
                            Text("PITCH")
                                .font(.mono(.subheadline, weight: .bold))
                                .foregroundStyle(showPitch ? .black : Color.secondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(showPitch ? theme.bass : Color.primary.opacity(0.08))
                                )
                        }
                        .buttonStyle(.plain)
                        .notMappable()
                    }

                    // Rhythm tab shows the per-algorithm controls panel.
                    // Selection lives in the rhythm pulldown below. Like
                    // every tab, clicking it while selected does nothing.
                    Button {
                        showAlgorithm = true
                        showPitch = false
                    } label: {
                        Text("RHYTHM")
                            .font(.mono(.subheadline, weight: .bold))
                            .foregroundStyle(showAlgorithm ? .black : Color.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(showAlgorithm
                                          ? theme.trackColor(selectedTrack, custom: patternView.customColor(for: selectedTrack))
                                          : Color.primary.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                    .notMappable()

                    ForEach(EditorTab.trailingTabs, id: \.self) { tab in
                        tabButton(tab)
                    }

                    // One "?" for the whole editor; it opens the chapter of
                    // whatever is showing.
                    ManualHelpButton(anchor: .forEditor(
                        tab: activeTab,
                        showingPitch: showPitch && patternView.isTonalEngine(for: selectedTrack),
                        showingAlgorithm: showAlgorithm,
                        fxShowsMaster: fxShowsMaster))
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            // Rhythm + engine selection pulldowns
            HStack(spacing: 8) {
                rhythmMenu
                PatternToolbar(engine: engine, track: selectedTrack)
                engineMenu
                RollButtons(
                    subject: "sound",
                    canStepBack: engine.rollHistory.canPopSound(track: selectedTrack),
                    rollDisabled: (patternView.params[selectedTrack] ?? [:]).isEmpty,
                    onMutate: { engine.rollSound(track: selectedTrack, kind: .mutate) },
                    onRandomise: { engine.rollSound(track: selectedTrack, kind: .randomise) },
                    onBack: { engine.stepBackSound(track: selectedTrack) })
                SoundPresetMenu(engine: engine, track: selectedTrack)
                Spacer()
            }
            .notMappable()
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            // Step rows: only shown for rhythm modes that genuinely depend
            // on the lane -- manual (editing surface), phase (source/shift/
            // result), polyrhythm (stem A/B/result). Algorithmic modes hide
            // it since the mini grid is just read-only output preview there.
            if showStepLane {
                editorStepRows
                    .notMappable()
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
            }

            // Tab content
            if showPitch && patternView.isTonalEngine(for: selectedTrack) {
                PitchEditor(patternView: patternView, engine: engine, track: selectedTrack)
                    .notMappable()
                    .frame(height: 300)
            } else if showAlgorithm {
                algorithmControlsView
                    .notMappable()
                    // Re-create after a roll or Back so the controls' @State reloads.
                    .id("\(selectedTrack)-\(engine.rollHistory.patternRevision(track: selectedTrack))")
            } else {
                switch activeTab {
                case .track:
                    TrackPanel(patternView: patternView, track: selectedTrack)
                case .sound:
                    SoundEditor(
                        patternView: patternView,
                        track: selectedTrack,
                        engine: engine,
                        onParamsChanged: onParamsChanged,
                        onEngineChanged: onEngineChanged
                    )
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
                        masterBusChain: masterBusChain ?? MasterBusChain(),
                        engine: engine,
                        showMaster: $fxShowsMaster
                    )
                    // FX opens on TRACK each time, as when FXPanel owned it.
                    .onDisappear { fxShowsMaster = false }
                }
            }
        }
        .background(theme.mantle)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        // Assign mode keeps the open tab (Sound and FX both hold targets)
        // and only leaves the pitch / algorithm views, which hold none.
        // `initial: true` covers the panel being created by the same
        // assign-mode transition (ContentView opens the editor).
        // Holding steps (Shift-click) turns to TRACK, where the VELOCITY
        // knob is; later Shift-clicks keep a tab the user picked since.
        .onChange(of: patternView.heldSteps != nil, initial: true) { _, held in
            guard held else { return }
            activeTab = .track
            showPitch = false
            showAlgorithm = false
        }
        .onChange(of: engine.modAssign.assigning, initial: true) { _, new in
            guard new != nil else { return }
            activeTab = EditorTab.onAssignStart(current: activeTab, showingPitch: showPitch,
                                                showingAlgorithm: showAlgorithm)
            showPitch = false
            showAlgorithm = false
        }
        // A trigger cell clicked in envelope assign mode (0.9.1 addendum 3).
        // `initial: true` covers a panel the same click opened.
        .onChange(of: engine.modAssign.soundTabRequest, initial: true) { _, request in
            guard request != nil, engine.modAssign.isAssigning else { return }
            activeTab = EditorTab.onTriggerCellClick
            showPitch = false
            showAlgorithm = false
        }
    }

    /// A TRACK / SOUND / FX tab button: selected when it is the active
    /// tab and neither PITCH nor RHYTHM is showing.
    private func tabButton(_ tab: EditorTab) -> some View {
        let isActive = activeTab == tab && !showPitch && !showAlgorithm
        return Button {
            activeTab = tab
            showPitch = false
            showAlgorithm = false
        } label: {
            Text(tab.rawValue)
                .font(.mono(.subheadline, weight: .bold))
                .foregroundStyle(isActive ? .black : Color.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isActive
                              ? theme.trackColor(selectedTrack, custom: patternView.customColor(for: selectedTrack))
                              : Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var algorithmControlsView: some View {
        let color = theme.trackColor(selectedTrack, custom: patternView.customColor(for: selectedTrack))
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
        let color = theme.trackColor(selectedTrack, custom: patternView.customColor(for: selectedTrack))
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
                              opacity: 1.0, editable: sourceEditable, showsEnvelopeDots: false)
                editorStepRow(label: shiftedLabel, steps: stemB, color: color,
                              opacity: 0.5, editable: false, showsEnvelopeDots: false)
                editorStepRow(label: "RESULT", steps: patternView.steps(for: selectedTrack),
                              color: color, opacity: 0.6, editable: false, showsEnvelopeDots: true)
            } else {
                // Single-stem: one row, editable in manual mode
                editorStepRow(
                    label: shortLabel(selectedTrack),
                    steps: patternView.steps(for: selectedTrack),
                    color: color, opacity: 1.0, editable: isManual, showsEnvelopeDots: true
                )
            }
        }
    }

    private func editorStepRow(label: String, steps: [Bool], color: Color,
                               opacity: Double, editable: Bool, showsEnvelopeDots: Bool) -> some View {
        MiniLaneRow(patternView: patternView, engine: engine, track: selectedTrack,
                    trackIndex: Const.tracks.firstIndex(of: selectedTrack) ?? -1,
                    label: label, steps: steps, color: color,
                    opacity: opacity, editable: editable, showsEnvelopeDots: showsEnvelopeDots)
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

    // MARK: - Pulldown menus

    private func rhythmModeTooltip(_ id: String) -> String {
        switch id {
        case "manual":     return "Manual -- toggle steps directly"
        case "euclidean":  return "Euclidean -- distribute k pulses across n steps as evenly as possible"
        case "aksak":      return "Aksak -- additive Balkan/Turkish meter from configurable beat-block sequences"
        case "poly":       return "Polyrhythm -- two independent step grids running together"
        case "phase":      return "Phase -- pattern that drifts in time, two stems out of sync"
        case "golomb":     return "Golomb -- ruler-based pattern with no two equal pairwise distances"
        case "drunk":      return "Drunk -- each step plays with chance DENSITY; a new roll only on REROLL or a DENSITY change"
        case "fib":        return "Fibonacci -- hits at 0,1,2,3,5,8,... over a chosen range, wrapped to the step grid"
        case "cell":       return "Cellular -- 1D cellular automaton (Wolfram rules) over the step grid"
        default:           return id
        }
    }

    @ViewBuilder
    private var rhythmMenu: some View {
        Menu {
            ForEach(rhythmOptions) { opt in
                Button {
                    patternView.setRhythmMode(track: selectedTrack, mode: opt.mode)
                } label: {
                    Label {
                        Text(opt.label)
                    } icon: {
                        if rhythmModeId(patternView.rhythmMode(for: selectedTrack)) == opt.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .tooltip(rhythmModeTooltip(opt.id))
            }
        } label: {
            pulldownLabel(prefix: "RHYTHM",
                          value: humanise(currentAlgorithmName))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Select rhythm generator")
        .tooltip("Select rhythm generator")
    }

    @ViewBuilder
    private var engineMenu: some View {
        Menu {
            ForEach(EngineMenuLayout.sections(SynthEngines.all), id: \.title) { section in
                Section(section.title) {
                    ForEach(Array(section.ungrouped.enumerated()), id: \.offset) { _, engine in
                        engineButton(engine)
                    }
                    ForEach(section.groups, id: \.name) { group in
                        Menu(group.name) {
                            ForEach(Array(group.members.enumerated()), id: \.offset) { _, engine in
                                engineButton(engine)
                            }
                        }
                    }
                }
            }
        } label: {
            pulldownLabel(prefix: "ENGINE",
                          value: humanise(patternView.engineName(for: selectedTrack)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Select synth engine")
        .tooltip("Select synth engine")
    }

    @ViewBuilder
    private func engineButton(_ engine: any SynthEngine) -> some View {
        let isActive = patternView.engineName(for: selectedTrack) == engine.name
        Button {
            onEngineChanged?(selectedTrack, engine)
        } label: {
            Label {
                HStack {
                    Text(humanise(engine.name))
                    Text("-- \(engine.subtitle)")
                        .foregroundStyle(.secondary)
                }
            } icon: {
                if isActive {
                    Image(systemName: "checkmark")
                }
            }
        }
        .tooltip(engine.subtitle)
    }

    /// See `String.humanisedIdentifier`.
    private func humanise(_ raw: String) -> String {
        raw.humanisedIdentifier
    }

    private func pulldownLabel(prefix: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(prefix)
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(Color.secondary)
            Text(value)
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

    // Stable identifier for the rhythm modes used by the pulldown's checkmark.
    private func rhythmModeId(_ mode: RhythmMode) -> String {
        switch mode {
        case .manual: return "manual"
        case .euclidean: return "euclidean"
        case .aksak: return "aksak"
        case .phase: return "phase"
        case .polyrhythm: return "poly"
        case .drunk: return "drunk"
        case .golomb: return "golomb"
        case .fibonacci: return "fib"
        case .cellular: return "cell"
        }
    }

    private struct RhythmOption: Identifiable {
        let id: String
        let label: String
        let mode: RhythmMode
    }

    private var rhythmOptions: [RhythmOption] {
        let steps = patternView.length(for: selectedTrack)
        return [
            RhythmOption(id: "manual", label: "Manual", mode: .manual),
            RhythmOption(id: "euclidean", label: "Euclidean",
                         mode: .euclidean(EuclideanGenerator(k: 3, n: steps))),
            RhythmOption(id: "aksak", label: "Aksak",
                         mode: .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: steps))),
            RhythmOption(id: "phase", label: "Phase",
                         mode: .phase(PhaseGenerator(
                            source: Array(patternView.steps(for: selectedTrack).prefix(steps)),
                            offset: 0))),
            RhythmOption(id: "poly", label: "Poly",
                         mode: .polyrhythm(PolyrhythmGenerator(
                            k1: 3, n1: steps, k2: 4, n2: steps))),
            RhythmOption(id: "drunk", label: "Drunk",
                         mode: .drunk(DrunkGenerator(density: 0.4, totalSteps: steps))),
            RhythmOption(id: "golomb", label: "Golomb",
                         mode: .golomb(GolombGenerator(order: 5, totalSteps: steps))),
            RhythmOption(id: "fib", label: "Fib",
                         mode: .fibonacci(FibonacciGenerator(totalSteps: steps))),
            RhythmOption(id: "cell", label: "Cell",
                         mode: .cellular(CellularGenerator(rule: 90, totalSteps: steps))),
        ]
    }
}

/// One row of the editor's mini step lane. Shows the grid's visible page
/// (its own view, so a Follow page flip re-renders the lane, not the
/// whole editor panel and its open menus). Cells past the track's end
/// get the past-end stripes and are not editable. On the single row and
/// the RESULT row, a hit that triggers envelopes through their selected
/// hits carries a bar along its bottom edge (`MiniLaneEnvelopeDots`).
private struct MiniLaneRow: View {
    let patternView: PatternView
    let engine: SequencerEngine
    let track: String
    let trackIndex: Int
    let label: String
    let steps: [Bool]
    let color: Color
    let opacity: Double
    let editable: Bool
    let showsEnvelopeDots: Bool

    var body: some View {
        let paging = engine.paging.clamped(masterLength: patternView.masterLength)
        let length = patternView.length(for: track)
        HStack(spacing: 4) {
            Text(label)
                .font(.mono(.caption, weight: .bold))
                .foregroundStyle(Color.secondary.opacity(0.6 * opacity))
                .frame(width: 56, alignment: .trailing)

            ForEach(0..<GridPaging.pageSize, id: \.self) { column in
                let step = paging.absoluteStep(column: column)
                if paging.isPastEnd(column: column, length: length) || step >= steps.count {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.primary.opacity(0.08 * (0.5 + 0.5 * opacity)))
                        .frame(height: 20)
                        .pastEndStripes(cornerRadius: 4)
                        .accessibilityHidden(true)
                } else {
                    let isOn = steps[step]
                    let dots = showsEnvelopeDots
                        ? MiniLaneEnvelopeDots.envelopes(track: trackIndex, step: step,
                                                         pattern: patternView.pending.selectedPattern,
                                                         envelopes: engine.envelopes, isHit: isOn)
                        : []
                    Button {
                        if editable {
                            patternView.toggleCell(track: track, step: step)
                        }
                    } label: {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(isOn
                                  ? color.opacity(0.4 * opacity + 0.6 * opacity)
                                  : Color.primary.opacity(0.08 * (0.5 + 0.5 * opacity)))
                            .frame(height: 20)
                            // One bar for any number of envelopes on the step
                            // (`MiniLaneEnvelopeDots.markerFrame`), outlined
                            // black so it shows on a cell of the accent colour.
                            .overlay(alignment: .bottom) {
                                if MiniLaneEnvelopeDots.showsMarker(dots) {
                                    Capsule()
                                        .fill(Color.accentColor)
                                        .overlay(Capsule().strokeBorder(
                                            Color.black, lineWidth: MiniLaneEnvelopeDots.markerOutline))
                                        .frame(height: MiniLaneEnvelopeDots.markerHeight)
                                        .padding(.horizontal, MiniLaneEnvelopeDots.markerInset)
                                        .padding(.bottom, MiniLaneEnvelopeDots.markerInset)
                                        .allowsHitTesting(false)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .disabled(!editable)
                    .tooltip(dots.isEmpty ? nil : MiniLaneEnvelopeDots.tooltip(dots))
                    .accessibilityLabel("\(label) step \(step + 1)")
                    .accessibilityValue((isOn ? "on" : "off")
                                        + (dots.isEmpty ? "" : ", triggers " + MiniLaneEnvelopeDots.tooltip(dots)))
                }
            }
        }
    }
}

/// How the ENGINE menu is laid out: a "Drums" section, then a "Pitched"
/// section (tonal engines, the ones that play notes from the PITCH tab).
/// Within a section, engines without a `group` come first in registry
/// order, then one submenu per group (FM) in encounter order. A headed
/// section shows on every macOS version; menu-item icons did not.
enum EngineMenuLayout {
    struct Group {
        let name: String
        let members: [any SynthEngine]
    }

    struct MenuSection {
        let title: String
        let ungrouped: [any SynthEngine]
        let groups: [Group]
    }

    static let drumsTitle = "Drums"
    static let pitchedTitle = "Pitched"

    static func sections(_ engines: [any SynthEngine]) -> [MenuSection] {
        [(drumsTitle, false), (pitchedTitle, true)].compactMap { title, tonal in
            let members = engines.filter { $0.isTonal == tonal }
            guard !members.isEmpty else { return nil }
            var groupNames: [String] = []
            for engine in members {
                if let g = engine.group, !groupNames.contains(g) { groupNames.append(g) }
            }
            return MenuSection(
                title: title,
                ungrouped: members.filter { $0.group == nil },
                groups: groupNames.map { name in
                    Group(name: name, members: members.filter { $0.group == name })
                })
        }
    }
}

import SwiftUI

struct FXPanel: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    let onFXChanged: (Int, FXState) -> Void
    let onMasterFXChanged: (FXState) -> Void
    let onDynamicsChanged: ([String: Double]) -> Void
    let onDelayChanged: (Int, Int, [String: Double]) -> Void
    let onReverbChanged: (Int, Int, [String: Double]) -> Void
    let onAnalogChanged: ([String: Double]) -> Void
    let masterBusChain: MasterBusChain

    @State private var showMaster = false
    @State private var masterBypass = false

    // Track FX state (local copy, pushed via callback)
    // (filterOn, filterType, filterFreq, filterRes, crushOn, crushRate, crushBits, stutterOn, stutterLen now in TrackFXUIState)

    // Delay state
    // (delayType, dlTime, dlFeedback, dlMix, dlSteps, dlTaps, dlDecay, dlFilter,
    //  dlDrive, dlTone, dlLfoRate, dlLfoDepth, dlChip, dlBands, dlBase, dlSpread, dlTilt,
    //  dlShift, dlGrain, dlFreq, dlPreset, dlLoss, dlImpedance now in TrackFXUIState)

    // Tape state
    @State private var tapeBypass = true
    @State private var tapeDrive: Double = 1.5
    @State private var tapeSatA: Double = 0.5
    @State private var tapeSatK: Double = 1.2
    @State private var tapeHeadBump: Double = 3.0
    @State private var tapeWow: Double = 0.003
    @State private var tapeFlutter: Double = 0.001
    @State private var tapeNoise: Double = 0.004
    @State private var tapeMix: Double = 0.85
    @State private var tapeSpeed: Double = 1

    // Transformer state
    @State private var xformBypass = true
    @State private var xformDrive: Double = 1.8
    @State private var xformSat: Double = 0.4
    @State private var xformHP: Double = 30
    @State private var xformResonance: Double = 0.05
    @State private var xformHarmonic: Double = 0.3
    @State private var xformFluxLeak: Double = 0.001
    @State private var xformMix: Double = 0.7
    @State private var xformCore: Double = 0

    // Valve state
    @State private var valveBypass = true
    @State private var valveDrive: Double = 2.0
    @State private var valveBias: Double = 0.5
    @State private var valveSagAmt: Double = 0.3
    @State private var valveSagAtk: Double = 10
    @State private var valveSagRel: Double = 250
    @State private var valveEven: Double = 0
    @State private var valveOutGain: Double = 0.7
    @State private var valveMix: Double = 0.6
    @State private var valveTube: Double = 0

    // Console Bus state
    @State private var busBypass = true
    @State private var busSlew: Double = 0.97
    @State private var busChannels: Double = 32
    @State private var busDrive: Double = 1.06
    @State private var busAsym: Double = 0.08
    @State private var busDensity: Double = 0.005
    @State private var busAirFreq: Double = 14000
    @State private var busAirGain: Double = 1.5
    @State private var busMix: Double = 1.0

    // Reverb state
    // (reverbType, rvSize, rvPredelay, rvDecay, rvDamping, rvDiffusion, rvLowCut, rvHighCut, rvMix,
    //  rvTension, rvBounce, rvTone, rvDrive, rvMod, rvDensity, rvGrain, rvPitch, rvSpread,
    //  rvModes, rvInharm now in TrackFXUIState)

    // Delay BPM sync state
    // (dlSyncEuclid, dlDivEuclid, dlSyncBBD, dlDivBBD, dlSyncPitch, dlDivPitch now in TrackFXUIState)

    @Environment(\.theme) private var theme

    private var color: Color { theme.trackColor(track) }

    /// Produces a two-way SwiftUI Binding to a specific field of the
    /// current track's `TrackFXUIState`, backed by PatternView. Reads
    /// and writes are automatically scoped to whichever track is
    /// currently selected -- switching tracks re-points every binding.
    private func trackBinding<T>(_ keyPath: WritableKeyPath<TrackFXUIState, T>) -> Binding<T> {
        Binding(
            get: { patternView.trackFX(track)[keyPath: keyPath] },
            set: { newValue in
                var state = patternView.trackFX(track)
                state[keyPath: keyPath] = newValue
                patternView.setTrackFX(track, state)
            }
        )
    }

    var body: some View {
        panelContent
            .onChange(of: patternView.trackFX(track).filterFreq) { pushState() }
            .onChange(of: patternView.trackFX(track).filterRes) { pushState() }
            .onChange(of: patternView.trackFX(track).filterType) { pushState() }
            .onChange(of: patternView.trackFX(track).crushRate) { pushState() }
            .onChange(of: patternView.trackFX(track).crushBits) { pushState() }
            .onChange(of: patternView.trackFX(track).stutterLen) { pushState() }
            .modifier(DelayObserverA(
                delayType: trackBinding(\.delayType), dlTime: trackBinding(\.dlTime),
                dlFeedback: trackBinding(\.dlFeedback), dlMix: trackBinding(\.dlMix),
                dlSteps: trackBinding(\.dlSteps), dlTaps: trackBinding(\.dlTaps),
                dlDecay: trackBinding(\.dlDecay), dlFilter: trackBinding(\.dlFilter),
                pushDelayState: pushDelayState))
            .modifier(DelayObserverB(
                dlDrive: trackBinding(\.dlDrive), dlTone: trackBinding(\.dlTone),
                dlLfoRate: trackBinding(\.dlLfoRate), dlLfoDepth: trackBinding(\.dlLfoDepth),
                dlChip: trackBinding(\.dlChip), dlBands: trackBinding(\.dlBands),
                dlBase: trackBinding(\.dlBase), dlSpread: trackBinding(\.dlSpread),
                dlTilt: trackBinding(\.dlTilt), dlShift: trackBinding(\.dlShift),
                dlGrain: trackBinding(\.dlGrain), dlFreq: trackBinding(\.dlFreq),
                dlPreset: trackBinding(\.dlPreset), dlLoss: trackBinding(\.dlLoss),
                dlImpedance: trackBinding(\.dlImpedance),
                pushDelayState: pushDelayState))
            .modifier(DelayObserverC(
                dlSyncEuclid: trackBinding(\.dlSyncEuclid), dlDivEuclid: trackBinding(\.dlDivEuclid),
                dlSyncBBD: trackBinding(\.dlSyncBBD), dlDivBBD: trackBinding(\.dlDivBBD),
                dlSyncPitch: trackBinding(\.dlSyncPitch), dlDivPitch: trackBinding(\.dlDivPitch),
                bpm: patternView.bpm,
                pushDelayState: pushDelayState))
            .modifier(ReverbObserverA(
                reverbType: trackBinding(\.reverbType), rvSize: trackBinding(\.rvSize),
                rvPredelay: trackBinding(\.rvPredelay), rvDecay: trackBinding(\.rvDecay),
                rvDamping: trackBinding(\.rvDamping), rvDiffusion: trackBinding(\.rvDiffusion),
                rvLowCut: trackBinding(\.rvLowCut), rvHighCut: trackBinding(\.rvHighCut),
                rvMix: trackBinding(\.rvMix),
                pushReverbState: pushReverbState))
            .modifier(ReverbObserverB(
                rvTension: trackBinding(\.rvTension), rvBounce: trackBinding(\.rvBounce),
                rvTone: trackBinding(\.rvTone), rvDrive: trackBinding(\.rvDrive),
                rvMod: trackBinding(\.rvMod), rvDensity: trackBinding(\.rvDensity),
                rvGrain: trackBinding(\.rvGrain), rvPitch: trackBinding(\.rvPitch),
                rvSpread: trackBinding(\.rvSpread), rvModes: trackBinding(\.rvModes),
                rvInharm: trackBinding(\.rvInharm),
                pushReverbState: pushReverbState))
            .modifier(TapeObserver(
                tapeBypass: $tapeBypass, tapeDrive: $tapeDrive,
                tapeSatA: $tapeSatA, tapeSatK: $tapeSatK,
                tapeHeadBump: $tapeHeadBump, tapeWow: $tapeWow,
                tapeFlutter: $tapeFlutter, tapeNoise: $tapeNoise,
                tapeMix: $tapeMix, tapeSpeed: $tapeSpeed,
                pushAnalogState: pushAnalogState))
            .modifier(XformObserver(
                xformBypass: $xformBypass, xformDrive: $xformDrive,
                xformSat: $xformSat, xformHP: $xformHP,
                xformResonance: $xformResonance, xformHarmonic: $xformHarmonic,
                xformFluxLeak: $xformFluxLeak, xformMix: $xformMix,
                xformCore: $xformCore,
                pushAnalogState: pushAnalogState))
            .modifier(ValveObserver(
                valveBypass: $valveBypass, valveDrive: $valveDrive,
                valveBias: $valveBias,
                valveSagAmt: $valveSagAmt, valveSagAtk: $valveSagAtk,
                valveSagRel: $valveSagRel,
                valveEven: $valveEven, valveOutGain: $valveOutGain,
                valveMix: $valveMix, valveTube: $valveTube,
                pushAnalogState: pushAnalogState))
            .modifier(BusObserver(
                busBypass: $busBypass,
                busSlew: $busSlew, busChannels: $busChannels,
                busDrive: $busDrive, busAsym: $busAsym,
                busDensity: $busDensity,
                busAirFreq: $busAirFreq, busAirGain: $busAirGain,
                busMix: $busMix,
                pushAnalogState: pushAnalogState))
    }

    @ViewBuilder
    private var panelContent: some View {
        HStack(alignment: .top, spacing: 12) {
            modeAndBypassStack
                .padding(.leading, 24)
                .padding(.vertical, 16)

            Divider()

            ScrollView(.horizontal, showsIndicators: true) {
                fxScrollContent
                    .padding(.vertical, 16)
                    .padding(.trailing, 32)
            }
            // Right-edge fade hints "more →" when content overflows the
            // viewport. Always-applied gradient that fades to the panel
            // background; with 32pt trailing padding inside the scroll, the
            // fade lands on empty padding when content fits (invisible) and
            // on actual content when it overflows (visible cue).
            .overlay(alignment: .trailing) {
                LinearGradient(
                    colors: [Color.clear, theme.mantle],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 32)
                .allowsHitTesting(false)
            }
        }
        // Lock the row's vertical size to its natural content height.
        // Without this, the inner ScrollView's vertical flexibility leaks
        // up and the HStack stretches to fill whatever the editor offers,
        // leaving empty chrome below the section knobs.
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var modeAndBypassStack: some View {
        VStack(spacing: 6) {
            Button {
                showMaster = false
            } label: {
                Text("TRACK")
                    .font(.mono(13, weight: .bold))
                    .foregroundStyle(!showMaster ? .black : Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(!showMaster ? color : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)

            Button {
                showMaster = true
            } label: {
                Text("MASTER")
                    .font(.mono(13, weight: .bold))
                    .foregroundStyle(showMaster ? .black : Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(showMaster ? theme.accent : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)

            Button {
                masterBypass.toggle()
                if masterBypass {
                    let empty = FXState()
                    onMasterFXChanged(empty)
                } else {
                    pushState()
                }
            } label: {
                Text("BYPASS")
                    .font(.mono(13, weight: .bold))
                    .foregroundStyle(masterBypass ? .black : Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(masterBypass ? theme.destructive : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
        }
        .fixedSize()
    }

    @ViewBuilder
    private var fxScrollContent: some View {
        // .top alignment keeps every section's pill row at the same Y; the
        // dividers expand to the tallest section's height so short/disabled
        // sections (e.g. delay or reverb set to Off) don't collapse toward
        // the middle of the row.
        HStack(alignment: .top, spacing: 24) {
            filterSection
            Divider()
            crushSection
            Divider()
            stutterSection
            if !showMaster {
                Divider()
                delaySection
            }
            if !showMaster {
                Divider()
                reverbSection
            }
            if showMaster {
                Divider()
                DynamicsPanel(chain: masterBusChain, onChanged: onDynamicsChanged)
                Divider()
                tapeSection
                Divider()
                xformSection
                Divider()
                valveSection
                Divider()
                busSection
            }
        }
    }

    @ViewBuilder
    private var filterSection: some View {
        VStack(spacing: 8) {
            Button {
                var st = patternView.trackFX(track)
                st.filterOn.toggle()
                patternView.setTrackFX(track, st)
                pushState()
            } label: {
                Text("FILTER")
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(patternView.trackFX(track).filterOn ? .black : Color.secondary.opacity(0.6))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(patternView.trackFX(track).filterOn ? color : theme.crust))
            }
            .buttonStyle(.plain)

            if patternView.trackFX(track).filterOn {
            HStack(spacing: 12) {
                KnobView(label: "FREQ", value: trackBinding(\.filterFreq), range: 20...20000, color: color, curve: 2.0, unit: "Hz")
                KnobView(label: "RES", value: trackBinding(\.filterRes), range: 0.5...20, color: color)

                VStack(spacing: 6) {
                    Menu {
                        Button {
                            var st = patternView.trackFX(track)
                            st.filterType = 0
                            patternView.setTrackFX(track, st)
                            pushState()
                        } label: {
                            HStack {
                                Text("Lowpass")
                                if Int(patternView.trackFX(track).filterType) == 0 { Image(systemName: "checkmark") }
                            }
                        }
                        Button {
                            var st = patternView.trackFX(track)
                            st.filterType = 1
                            patternView.setTrackFX(track, st)
                            pushState()
                        } label: {
                            HStack {
                                Text("Highpass")
                                if Int(patternView.trackFX(track).filterType) == 1 { Image(systemName: "checkmark") }
                            }
                        }
                        Button {
                            var st = patternView.trackFX(track)
                            st.filterType = 2
                            patternView.setTrackFX(track, st)
                            pushState()
                        } label: {
                            HStack {
                                Text("Bandpass")
                                if Int(patternView.trackFX(track).filterType) == 2 { Image(systemName: "checkmark") }
                            }
                        }
                    } label: {
                        Text(["LP", "HP", "BP"][Int(patternView.trackFX(track).filterType)])
                            .font(.mono(11, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(theme.crust)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()

                    Text("TYPE")
                        .font(.mono(11, weight: .semibold))
                        .foregroundStyle(Color.secondary.opacity(0.6))
                }
                .frame(width: KnobView.slotWidth)
            }
            }
        }
    }

    @ViewBuilder
    private var crushSection: some View {
        VStack(spacing: 8) {
            Button {
                var st = patternView.trackFX(track)
                st.crushOn.toggle()
                patternView.setTrackFX(track, st)
                pushState()
            } label: {
                Text("CRUSH")
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(patternView.trackFX(track).crushOn ? .black : Color.secondary.opacity(0.6))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(patternView.trackFX(track).crushOn ? color : theme.crust))
            }
            .buttonStyle(.plain)

            if patternView.trackFX(track).crushOn {
                HStack(spacing: 12) {
                    KnobView(label: "RATE", value: trackBinding(\.crushRate), range: 1...44, color: color)
                    KnobView(label: "BITS", value: trackBinding(\.crushBits), range: 1...16, color: color, unit: "bit")
                }
            }
        }
    }

    @ViewBuilder
    private var stutterSection: some View {
        VStack(spacing: 8) {
            Button {
                var st = patternView.trackFX(track)
                st.stutterOn.toggle()
                patternView.setTrackFX(track, st)
                pushState()
            } label: {
                Text("STUTTER")
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(patternView.trackFX(track).stutterOn ? .black : Color.secondary.opacity(0.6))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(patternView.trackFX(track).stutterOn ? color : theme.crust))
            }
            .buttonStyle(.plain)

            if patternView.trackFX(track).stutterOn {
                KnobView(
                    label: "LEN",
                    displayLabel: stutterDivisionLabel(Int(patternView.trackFX(track).stutterLen)),
                    value: trackBinding(\.stutterLen),
                    range: 1...16,
                    color: color
                )
            }
        }
    }

    /// Musical-fraction label for the stutter length knob (1 step = 1/16, 2 = 1/8, etc.).
    /// Reduces N/16 to lowest terms via gcd.
    private func stutterDivisionLabel(_ len: Int) -> String {
        let n = max(1, min(16, len))
        let g = gcd(n, 16)
        return "\(n / g)/\(16 / g)"
    }

    private func gcd(_ a: Int, _ b: Int) -> Int {
        var x = a
        var y = b
        while y != 0 {
            (x, y) = (y, x % y)
        }
        return x
    }

    @ViewBuilder
    private var delaySection: some View {
        VStack(spacing: 8) {
            Menu {
                Button {
                    var st = patternView.trackFX(track); st.delayType = 0
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text("Off"); if Int(patternView.trackFX(track).delayType) == 0 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.delayType = 1
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text("Euclidean"); if Int(patternView.trackFX(track).delayType) == 1 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.delayType = 2
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text("BBD"); if Int(patternView.trackFX(track).delayType) == 2 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.delayType = 3
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text("Per-Band"); if Int(patternView.trackFX(track).delayType) == 3 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.delayType = 4
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text("Pitch-Shift"); if Int(patternView.trackFX(track).delayType) == 4 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.delayType = 5
                    patternView.setTrackFX(track, st); pushDelayState()
                } label: {
                    HStack { Text("Waveguide"); if Int(patternView.trackFX(track).delayType) == 5 { Image(systemName: "checkmark") } }
                }
            } label: {
                Text(["DELAY", "EUCLID", "BBD", "BAND", "PITCH", "WGUIDE"][Int(patternView.trackFX(track).delayType)])
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(Int(patternView.trackFX(track).delayType) > 0 ? .black : Color.secondary.opacity(0.6))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Int(patternView.trackFX(track).delayType) > 0 ? color : theme.crust))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .help(["No delay", "Euclidean delay", "BBD / PT2399 bucket-brigade", "Per-band delay", "Pitch-shift delay", "Waveguide network delay"][Int(patternView.trackFX(track).delayType)])

            if Int(patternView.trackFX(track).delayType) > 0 {
                HStack(spacing: 12) {
                    delayKnobs
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var delayKnobs: some View {
        let dt = Int(patternView.trackFX(track).delayType)
        switch dt {
        case 1: // Euclidean
            KnobView(label: "STEPS", value: trackBinding(\.dlSteps), range: 4...32, color: color)
            KnobView(label: "TAPS", value: trackBinding(\.dlTaps), range: 1...16, color: color)
            euclidTimeControl
            KnobView(label: "FDBK", value: trackBinding(\.dlFeedback), range: 0...0.9, color: color)
            KnobView(label: "DECAY", value: trackBinding(\.dlDecay), range: 0.3...1, color: color)
            KnobView(label: "FILTER", value: trackBinding(\.dlFilter), range: 500...18000, color: color, curve: 2.0, unit: "Hz")
            KnobView(label: "MIX", value: trackBinding(\.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 2: // BBD
            bbdTimeControl
            KnobView(label: "FDBK", value: trackBinding(\.dlFeedback), range: 0...0.9, color: color)
            KnobView(label: "DRIVE", value: trackBinding(\.dlDrive), range: 0.5...3, color: color)
            KnobView(label: "TONE", value: trackBinding(\.dlTone), range: 0...1, color: color)
            KnobView(label: "LFO RT", value: trackBinding(\.dlLfoRate), range: 0...10, color: color)
            KnobView(label: "LFO DP", value: trackBinding(\.dlLfoDepth), range: 0...0.5, color: color)
            chipMenu
            KnobView(label: "MIX", value: trackBinding(\.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 3: // Per-Band
            bandsMenu
            KnobView(label: "BASE", value: trackBinding(\.dlBase), range: 10...1000, color: color, curve: 2.0)
            KnobView(label: "SPREAD", value: trackBinding(\.dlSpread), range: 0...500, color: color)
            KnobView(label: "FDBK", value: trackBinding(\.dlFeedback), range: 0...0.85, color: color)
            KnobView(label: "TILT", value: trackBinding(\.dlTilt), range: 0.5...1.5, color: color)
            KnobView(label: "FILTER", value: trackBinding(\.dlFilter), range: 500...18000, color: color, curve: 2.0, unit: "Hz")
            KnobView(label: "MIX", value: trackBinding(\.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 4: // Pitch-Shift
            pitchTimeControl
            shiftMenu
            KnobView(label: "FDBK", value: trackBinding(\.dlFeedback), range: 0...0.85, color: color)
            KnobView(label: "GRAIN", value: trackBinding(\.dlGrain), range: 20...120, color: color)
            KnobView(label: "FILTER", value: trackBinding(\.dlFilter), range: 1000...20000, color: color, curve: 2.0, unit: "Hz")
            KnobView(label: "MIX", value: trackBinding(\.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 5: // Waveguide
            KnobView(label: "FREQ", value: trackBinding(\.dlFreq), range: 40...2000, color: color, curve: 2.0, unit: "Hz")
            presetMenu
            KnobView(label: "DECAY", value: trackBinding(\.dlLoss), range: 0.8...0.9999, color: color)
            KnobView(label: "IMPED", value: trackBinding(\.dlImpedance), range: 1...4, color: color)
            KnobView(label: "DRIVE", value: trackBinding(\.dlDrive), range: 0.5...3, color: color)
            KnobView(label: "MIX", value: trackBinding(\.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        default:
            EmptyView()
        }
    }

    private func syncToggle(isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            pushDelayState()
        } label: {
            Text("SYNC")
                .font(.mono(9, weight: .bold))
                .foregroundStyle(isOn.wrappedValue ? .black : Color.secondary.opacity(0.6))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 3)
                    .fill(isOn.wrappedValue ? color : theme.crust))
        }
        .buttonStyle(.plain)
    }

    private var euclidTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncEuclid {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivEuclid), bpm: patternView.bpm),
                    value: trackBinding(\.dlDivEuclid),
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: trackBinding(\.dlTime), range: 10...250, color: color, unit: "ms")
            }
            syncToggle(isOn: trackBinding(\.dlSyncEuclid))
        }
    }

    private var bbdTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncBBD {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivBBD), bpm: patternView.bpm),
                    value: trackBinding(\.dlDivBBD),
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: trackBinding(\.dlTime), range: 10...1365, color: color, curve: 2.0, unit: "ms")
            }
            syncToggle(isOn: trackBinding(\.dlSyncBBD))
        }
    }

    private var pitchTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncPitch {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivPitch), bpm: patternView.bpm),
                    value: trackBinding(\.dlDivPitch),
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: trackBinding(\.dlTime), range: 10...2000, color: color, curve: 2.0, unit: "ms")
            }
            syncToggle(isOn: trackBinding(\.dlSyncPitch))
        }
    }

    private var chipMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(Array(["MN3005", "MN3205", "SAD1024", "PT2399"].enumerated()), id: \.offset) { idx, name in
                    Button {
                        var st = patternView.trackFX(track); st.dlChip = Double(idx)
                        patternView.setTrackFX(track, st); pushDelayState()
                    } label: {
                        HStack { Text(name); if Int(patternView.trackFX(track).dlChip) == idx { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text(["MN3005", "MN3205", "SAD1024", "PT2399"][Int(patternView.trackFX(track).dlChip)])
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.crust)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            Text("CHIP")
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
    }

    private var bandsMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(2...4, id: \.self) { n in
                    Button {
                        var st = patternView.trackFX(track); st.dlBands = Double(n)
                        patternView.setTrackFX(track, st); pushDelayState()
                    } label: {
                        HStack { Text("\(n)"); if Int(patternView.trackFX(track).dlBands) == n { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text("\(Int(patternView.trackFX(track).dlBands))")
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.crust)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            Text("BANDS")
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
    }

    private var shiftMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(-24...24, id: \.self) { st in
                    Button {
                        var fxSt = patternView.trackFX(track); fxSt.dlShift = Double(st)
                        patternView.setTrackFX(track, fxSt); pushDelayState()
                    } label: {
                        HStack { Text("\(st > 0 ? "+" : "")\(st) st"); if Int(patternView.trackFX(track).dlShift) == st { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text("\(Int(patternView.trackFX(track).dlShift) > 0 ? "+" : "")\(Int(patternView.trackFX(track).dlShift)) st")
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.crust)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            Text("SHIFT")
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
    }

    private var presetMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(Array(["Unison", "Fifth", "Metal", "Custom"].enumerated()), id: \.offset) { idx, name in
                    Button {
                        var st = patternView.trackFX(track); st.dlPreset = Double(idx)
                        patternView.setTrackFX(track, st); pushDelayState()
                    } label: {
                        HStack { Text(name); if Int(patternView.trackFX(track).dlPreset) == idx { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text(["Unison", "Fifth", "Metal", "Custom"][Int(patternView.trackFX(track).dlPreset)])
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.crust)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            Text("PRESET")
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
    }

    private func pushDelayState() {
        let st = patternView.trackFX(track)
        let dt = Int(st.delayType)
        var params: [String: Double] = ["dl_mix": st.dlMix]
        switch dt {
        case 1:
            params["dl_steps"] = st.dlSteps; params["dl_taps"] = st.dlTaps
            params["dl_time"] = st.dlSyncEuclid
                ? DelayDivision.msAt(index: Int(st.dlDivEuclid), bpm: patternView.bpm)
                : st.dlTime
            params["dl_feedback"] = st.dlFeedback
            params["dl_decay"] = st.dlDecay; params["dl_filter"] = st.dlFilter
        case 2:
            params["dl_time"] = st.dlSyncBBD
                ? DelayDivision.msAt(index: Int(st.dlDivBBD), bpm: patternView.bpm)
                : st.dlTime
            params["dl_feedback"] = st.dlFeedback
            params["dl_drive"] = st.dlDrive; params["dl_tone"] = st.dlTone
            params["dl_lfo_rate"] = st.dlLfoRate; params["dl_lfo_depth"] = st.dlLfoDepth
            params["dl_chip"] = st.dlChip
        case 3:
            params["dl_bands"] = st.dlBands; params["dl_base"] = st.dlBase
            params["dl_spread"] = st.dlSpread; params["dl_feedback"] = st.dlFeedback
            params["dl_tilt"] = st.dlTilt; params["dl_filter"] = st.dlFilter
        case 4:
            params["dl_time"] = st.dlSyncPitch
                ? DelayDivision.msAt(index: Int(st.dlDivPitch), bpm: patternView.bpm)
                : st.dlTime
            params["dl_shift"] = st.dlShift
            params["dl_feedback"] = st.dlFeedback; params["dl_grain"] = st.dlGrain
            params["dl_filter"] = st.dlFilter
        case 5:
            params["dl_freq"] = st.dlFreq; params["dl_preset"] = st.dlPreset
            params["dl_loss"] = st.dlLoss; params["dl_feedback"] = st.dlFeedback
            params["dl_impedance"] = st.dlImpedance; params["dl_drive"] = st.dlDrive
        default: break
        }
        onDelayChanged(trackIndex, dt, params)
    }

    @ViewBuilder
    private var reverbSection: some View {
        VStack(spacing: 8) {
            Menu {
                Button {
                    var st = patternView.trackFX(track); st.reverbType = 0
                    patternView.setTrackFX(track, st); pushReverbState()
                } label: {
                    HStack { Text("Off"); if Int(patternView.trackFX(track).reverbType) == 0 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.reverbType = 1
                    patternView.setTrackFX(track, st); pushReverbState()
                } label: {
                    HStack { Text("FDN"); if Int(patternView.trackFX(track).reverbType) == 1 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.reverbType = 2
                    patternView.setTrackFX(track, st); pushReverbState()
                } label: {
                    HStack { Text("Spring"); if Int(patternView.trackFX(track).reverbType) == 2 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.reverbType = 3
                    patternView.setTrackFX(track, st); pushReverbState()
                } label: {
                    HStack { Text("Diffusion"); if Int(patternView.trackFX(track).reverbType) == 3 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.reverbType = 4
                    patternView.setTrackFX(track, st); pushReverbState()
                } label: {
                    HStack { Text("Granular"); if Int(patternView.trackFX(track).reverbType) == 4 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.reverbType = 5
                    patternView.setTrackFX(track, st); pushReverbState()
                } label: {
                    HStack { Text("Plate"); if Int(patternView.trackFX(track).reverbType) == 5 { Image(systemName: "checkmark") } }
                }
                Button {
                    var st = patternView.trackFX(track); st.reverbType = 6
                    patternView.setTrackFX(track, st); pushReverbState()
                } label: {
                    HStack { Text("Modal"); if Int(patternView.trackFX(track).reverbType) == 6 { Image(systemName: "checkmark") } }
                }
            } label: {
                Text(["REVERB", "FDN", "SPRING", "DIFF", "GRAIN", "PLATE", "MODAL"][Int(patternView.trackFX(track).reverbType)])
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(Int(patternView.trackFX(track).reverbType) > 0 ? .black : Color.secondary.opacity(0.6))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Int(patternView.trackFX(track).reverbType) > 0 ? color : theme.crust))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .help(["No reverb", "FDN reverb", "Spring reverb", "Diffusion reverb", "Granular reverb", "Plate reverb", "Modal reverb"][Int(patternView.trackFX(track).reverbType)])

            if Int(patternView.trackFX(track).reverbType) > 0 {
                HStack(spacing: 12) {
                    reverbKnobs
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var reverbKnobs: some View {
        let rt = Int(patternView.trackFX(track).reverbType)
        switch rt {
        case 1: // FDN
            KnobView(label: "SIZE", value: trackBinding(\.rvSize), range: 0.1...3.0, color: color)
            KnobView(label: "PREDLY", value: trackBinding(\.rvPredelay), range: 0...100, color: color, unit: "ms")
            KnobView(label: "DECAY", value: trackBinding(\.rvDecay), range: 0.1...20, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: trackBinding(\.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100)
            KnobView(label: "DIFF", value: trackBinding(\.rvDiffusion), range: 0...1, color: color, unit: "%", valueScale: 100)
            KnobView(label: "LOCUT", value: trackBinding(\.rvLowCut), range: 20...500, color: color, curve: 2.0, unit: "Hz")
            KnobView(label: "HICUT", value: trackBinding(\.rvHighCut), range: 1000...20000, color: color, curve: 2.0, unit: "Hz")
            KnobView(label: "MIX", value: trackBinding(\.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 2: // Spring
            KnobView(label: "TENS", value: trackBinding(\.rvTension), range: 0...1, color: color)
            KnobView(label: "DECAY", value: trackBinding(\.rvDecay), range: 0.5...8, color: color, curve: 2.0)
            KnobView(label: "BOUNCE", value: trackBinding(\.rvBounce), range: 0...1, color: color)
            KnobView(label: "TONE", value: trackBinding(\.rvTone), range: 0...1, color: color)
            KnobView(label: "DAMP", value: trackBinding(\.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100)
            KnobView(label: "DRIVE", value: trackBinding(\.rvDrive), range: 0.5...3, color: color)
            KnobView(label: "MIX", value: trackBinding(\.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 3: // Diffusion
            KnobView(label: "SIZE", value: trackBinding(\.rvSize), range: 0.2...2.0, color: color)
            KnobView(label: "DECAY", value: trackBinding(\.rvDecay), range: 0.3...8, color: color, curve: 2.0)
            KnobView(label: "DIFF", value: trackBinding(\.rvDiffusion), range: 0...1, color: color, unit: "%", valueScale: 100)
            KnobView(label: "DAMP", value: trackBinding(\.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100)
            KnobView(label: "MOD", value: trackBinding(\.rvMod), range: 0...1, color: color)
            KnobView(label: "LOCUT", value: trackBinding(\.rvLowCut), range: 20...500, color: color, curve: 2.0, unit: "Hz")
            KnobView(label: "HICUT", value: trackBinding(\.rvHighCut), range: 1000...20000, color: color, curve: 2.0, unit: "Hz")
            KnobView(label: "MIX", value: trackBinding(\.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 4: // Granular
            KnobView(label: "SIZE", value: trackBinding(\.rvSize), range: 0.1...4.0, color: color)
            KnobView(label: "DENS", value: trackBinding(\.rvDensity), range: 0...1, color: color)
            KnobView(label: "GRAIN", value: trackBinding(\.rvGrain), range: 20...500, color: color)
            KnobView(label: "DECAY", value: trackBinding(\.rvDecay), range: 0.5...10, color: color, curve: 2.0)
            KnobView(label: "PITCH", value: trackBinding(\.rvPitch), range: -12...12, color: color)
            KnobView(label: "SPRD", value: trackBinding(\.rvSpread), range: 0...1, color: color)
            KnobView(label: "MIX", value: trackBinding(\.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 5: // Plate
            KnobView(label: "SIZE", value: trackBinding(\.rvSize), range: 0.3...2.0, color: color)
            KnobView(label: "DECAY", value: trackBinding(\.rvDecay), range: 0.3...10, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: trackBinding(\.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100)
            KnobView(label: "DIFF", value: trackBinding(\.rvDiffusion), range: 0...1, color: color, unit: "%", valueScale: 100)
            KnobView(label: "MOD", value: trackBinding(\.rvMod), range: 0...1, color: color)
            KnobView(label: "LOCUT", value: trackBinding(\.rvLowCut), range: 20...500, color: color, curve: 2.0, unit: "Hz")
            KnobView(label: "MIX", value: trackBinding(\.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        case 6: // Modal
            KnobView(label: "DECAY", value: trackBinding(\.rvDecay), range: 0.3...10, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: trackBinding(\.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100)
            KnobView(label: "TONE", value: trackBinding(\.rvTone), range: 20...4000, color: color, curve: 2.0)
            modesMenu
            KnobView(label: "INHRM", value: trackBinding(\.rvInharm), range: 0...1, color: color)
            KnobView(label: "DRIVE", value: trackBinding(\.rvDrive), range: 0.5...3, color: color)
            KnobView(label: "MIX", value: trackBinding(\.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100)
        default:
            EmptyView()
        }
    }

    private var modesMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(Array(["Bell", "Bar", "Plate", "Cymbal", "Custom"].enumerated()), id: \.offset) { idx, name in
                    Button {
                        var st = patternView.trackFX(track); st.rvModes = Double(idx)
                        patternView.setTrackFX(track, st); pushReverbState()
                    } label: {
                        HStack { Text(name); if Int(patternView.trackFX(track).rvModes) == idx { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text(["Bell", "Bar", "Plate", "Cymbal", "Custom"][Int(patternView.trackFX(track).rvModes)])
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.crust)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            Text("MODES")
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
    }

    private func pushReverbState() {
        let st = patternView.trackFX(track)
        let rt = Int(st.reverbType)
        var params: [String: Double] = ["rv_mix": st.rvMix]
        switch rt {
        case 1:
            params["rv_size"] = st.rvSize; params["rv_predelay"] = st.rvPredelay
            params["rv_decay"] = st.rvDecay; params["rv_damping"] = st.rvDamping
            params["rv_diffusion"] = st.rvDiffusion
            params["rv_low_cut"] = st.rvLowCut; params["rv_high_cut"] = st.rvHighCut
        case 2:
            params["rv_tension"] = st.rvTension; params["rv_decay"] = st.rvDecay
            params["rv_bounce"] = st.rvBounce; params["rv_tone"] = st.rvTone
            params["rv_damping"] = st.rvDamping; params["rv_drive"] = st.rvDrive
        case 3:
            params["rv_size"] = st.rvSize; params["rv_decay"] = st.rvDecay
            params["rv_diffusion"] = st.rvDiffusion; params["rv_damping"] = st.rvDamping
            params["rv_mod"] = st.rvMod
            params["rv_low_cut"] = st.rvLowCut; params["rv_high_cut"] = st.rvHighCut
        case 4:
            params["rv_size"] = st.rvSize; params["rv_density"] = st.rvDensity
            params["rv_grain"] = st.rvGrain; params["rv_decay"] = st.rvDecay
            params["rv_pitch"] = st.rvPitch; params["rv_spread"] = st.rvSpread
        case 5:
            params["rv_size"] = st.rvSize; params["rv_decay"] = st.rvDecay
            params["rv_damping"] = st.rvDamping; params["rv_diffusion"] = st.rvDiffusion
            params["rv_mod"] = st.rvMod; params["rv_low_cut"] = st.rvLowCut
        case 6:
            params["rv_decay"] = st.rvDecay; params["rv_damping"] = st.rvDamping
            params["rv_tone"] = st.rvTone; params["rv_modes"] = st.rvModes
            params["rv_inharm"] = st.rvInharm; params["rv_drive"] = st.rvDrive
        default: break
        }
        onReverbChanged(trackIndex, rt, params)
    }

    private func pushAnalogState() {
        let params: [String: Double] = [
            // Tape
            "tape_drive": tapeDrive, "tape_sat_a": tapeSatA, "tape_sat_k": tapeSatK,
            "tape_head_bump": tapeHeadBump, "tape_wow": tapeWow,
            "tape_flutter": tapeFlutter, "tape_noise": tapeNoise,
            "tape_mix": tapeMix, "tape_speed": tapeSpeed,
            "tape_bypass": tapeBypass ? 1 : 0,
            // Transformer
            "xform_drive": xformDrive, "xform_sat": xformSat, "xform_hp": xformHP,
            "xform_resonance": xformResonance, "xform_harmonic": xformHarmonic,
            "xform_flux_leak": xformFluxLeak, "xform_mix": xformMix,
            "xform_core": xformCore,
            "xform_bypass": xformBypass ? 1 : 0,
            // Valve
            "valve_drive": valveDrive, "valve_bias": valveBias,
            "valve_sag_amt": valveSagAmt, "valve_sag_atk": valveSagAtk,
            "valve_sag_rel": valveSagRel, "valve_even": valveEven,
            "valve_out_gain": valveOutGain, "valve_mix": valveMix,
            "valve_tube": valveTube,
            "valve_bypass": valveBypass ? 1 : 0,
            // Console Bus
            "bus_slew": busSlew, "bus_channels": busChannels,
            "bus_drive": busDrive, "bus_asym": busAsym,
            "bus_density": busDensity,
            "bus_air_freq": busAirFreq, "bus_air_gain": busAirGain,
            "bus_mix": busMix,
            "bus_bypass": busBypass ? 1 : 0
        ]
        onAnalogChanged(params)
    }

    @ViewBuilder
    private var tapeSection: some View {
        VStack(spacing: 8) {
            Button {
                tapeBypass.toggle()
                pushAnalogState()
            } label: {
                Text(tapeBypass ? "TAPE OFF" : "TAPE")
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(tapeBypass ? Color.secondary.opacity(0.6) : .black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(tapeBypass ? theme.crust : theme.accent))
            }
            .buttonStyle(.plain)

            if !tapeBypass {
                HStack(spacing: 12) {
                    KnobView(label: "DRIVE", value: $tapeDrive, range: 0.5...4, color: theme.accent)
                    tapeSpeedMenu
                    KnobView(label: "SAT A", value: $tapeSatA, range: 0.1...2, color: theme.accent, curve: 2.0)
                    KnobView(label: "SAT K", value: $tapeSatK, range: 0.1...5, color: theme.accent, curve: 2.0)
                    KnobView(label: "HEAD", value: $tapeHeadBump, range: 0...8, color: theme.accent)
                    KnobView(label: "WOW", value: $tapeWow, range: 0...0.02, color: theme.accent)
                    KnobView(label: "FLUT", value: $tapeFlutter, range: 0...0.01, color: theme.accent)
                    KnobView(label: "NOISE", value: $tapeNoise, range: 0...0.05, color: theme.accent)
                    KnobView(label: "MIX", value: $tapeMix, range: 0...1, color: theme.accent)
                }
            }
        }
        .fixedSize()
    }

    private var tapeSpeedMenu: some View {
        let labels = ["7.5", "15", "30"]
        let idx = max(0, min(labels.count - 1, Int(tapeSpeed)))
        return VStack(spacing: 6) {
            Menu {
                ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                    Button {
                        tapeSpeed = Double(i)
                    } label: {
                        if i == idx {
                            Label("\(label) ips", systemImage: "checkmark")
                        } else {
                            Text("\(label) ips")
                        }
                    }
                }
            } label: {
                Text(labels[idx])
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.crust)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()

            Text("SPEED")
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var xformSection: some View {
        VStack(spacing: 8) {
            Button {
                xformBypass.toggle()
                pushAnalogState()
            } label: {
                Text(xformBypass ? "SAT OFF" : "SAT")
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(xformBypass ? Color.secondary.opacity(0.6) : .black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(xformBypass ? theme.crust : theme.accent))
            }
            .buttonStyle(.plain)

            if !xformBypass {
                HStack(spacing: 12) {
                    KnobView(label: "DRIVE", value: $xformDrive, range: 0.5...4, color: theme.accent)
                    xformCoreMenu
                    KnobView(label: "AMOUNT", value: $xformSat, range: 0...1, color: theme.accent)
                    KnobView(label: "HP", value: $xformHP, range: 10...120, color: theme.accent)
                    KnobView(label: "RESO", value: $xformResonance, range: 0...0.3, color: theme.accent)
                    KnobView(label: "HARM", value: $xformHarmonic, range: 0...1, color: theme.accent)
                    KnobView(label: "LEAK", value: $xformFluxLeak, range: 0...0.05, color: theme.accent)
                    KnobView(label: "MIX", value: $xformMix, range: 0...1, color: theme.accent)
                }
            }
        }
        .fixedSize()
    }

    private var xformCoreMenu: some View {
        let labels = ["Neve", "API", "Vintage", "Custom"]
        let idx = max(0, min(labels.count - 1, Int(xformCore)))
        return VStack(spacing: 6) {
            Menu {
                ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                    Button {
                        xformCore = Double(i)
                    } label: {
                        if i == idx {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                Text(labels[idx])
                    .font(.mono(11, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.crust)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()

            Text("CORE")
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var valveSection: some View {
        VStack(spacing: 8) {
            Button {
                valveBypass.toggle()
                pushAnalogState()
            } label: {
                Text(valveBypass ? "VALVE OFF" : "VALVE")
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(valveBypass ? Color.secondary.opacity(0.6) : .black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(valveBypass ? theme.crust : theme.accent))
            }
            .buttonStyle(.plain)

            if !valveBypass {
                HStack(spacing: 12) {
                    KnobView(label: "DRIVE", value: $valveDrive, range: 0.5...6, color: theme.accent)
                    KnobView(label: "BIAS", value: $valveBias, range: 0.3...0.8, color: theme.accent)
                    KnobView(label: "SAG", value: $valveSagAmt, range: 0...1, color: theme.accent)
                    KnobView(label: "SAG ATK", value: $valveSagAtk, range: 1...50, color: theme.accent)
                    KnobView(label: "SAG REL", value: $valveSagRel, range: 50...1000, color: theme.accent)
                    KnobView(label: "EVEN", value: $valveEven, range: 0...1, color: theme.accent)
                    KnobView(label: "OUT", value: $valveOutGain, range: 0.1...2, color: theme.accent)
                    KnobView(label: "MIX", value: $valveMix, range: 0...1, color: theme.accent)
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var busSection: some View {
        VStack(spacing: 8) {
            Button {
                busBypass.toggle()
                pushAnalogState()
            } label: {
                Text(busBypass ? "BUS OFF" : "BUS")
                    .font(.mono(11, weight: .bold))
                    .foregroundStyle(busBypass ? Color.secondary.opacity(0.6) : .black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(busBypass ? theme.crust : theme.accent))
            }
            .buttonStyle(.plain)

            if !busBypass {
                HStack(spacing: 12) {
                    KnobView(label: "SLEW", value: $busSlew, range: 0.85...1, color: theme.accent)
                    KnobView(label: "CH", value: $busChannels, range: 8...64, color: theme.accent)
                    KnobView(label: "DRIVE", value: $busDrive, range: 1...1.3, color: theme.accent)
                    KnobView(label: "ASYM", value: $busAsym, range: 0...0.3, color: theme.accent)
                    KnobView(label: "DENS", value: $busDensity, range: 0...0.02, color: theme.accent)
                    KnobView(label: "AIR FQ", value: $busAirFreq, range: 8000...20000, color: theme.accent)
                    KnobView(label: "AIR DB", value: $busAirGain, range: -3...6, color: theme.accent)
                    KnobView(label: "MIX", value: $busMix, range: 0...1, color: theme.accent)
                }
            }
        }
        .fixedSize()
    }

    private func pushState() {
        let fx = patternView.trackFX(track)
        var state = FXState()
        state.filterOn = fx.filterOn
        state.filterType = Int(fx.filterType)
        state.filterFreq = Float(fx.filterFreq)
        state.filterRes = Float(fx.filterRes)
        state.recalculateFilter(sampleRate: Float(Const.sampleRate))
        state.crushOn = fx.crushOn
        state.crushRate = Int(fx.crushRate)
        state.crushBits = Int(fx.crushBits)
        state.stutterOn = fx.stutterOn
        state.stutterLen = Int(fx.stutterLen)

        if showMaster {
            onMasterFXChanged(state)
        } else {
            onFXChanged(trackIndex, state)
        }
    }
}

// MARK: - Delay onChange helpers

private struct DelayObserverA: ViewModifier {
    @Binding var delayType: Double
    @Binding var dlTime: Double
    @Binding var dlFeedback: Double
    @Binding var dlMix: Double
    @Binding var dlSteps: Double
    @Binding var dlTaps: Double
    @Binding var dlDecay: Double
    @Binding var dlFilter: Double
    let pushDelayState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: delayType) { pushDelayState() }
            .onChange(of: dlTime) { pushDelayState() }
            .onChange(of: dlFeedback) { pushDelayState() }
            .onChange(of: dlMix) { pushDelayState() }
            .onChange(of: dlSteps) { pushDelayState() }
            .onChange(of: dlTaps) { pushDelayState() }
            .onChange(of: dlDecay) { pushDelayState() }
            .onChange(of: dlFilter) { pushDelayState() }
    }
}

private struct DelayObserverC: ViewModifier {
    @Binding var dlSyncEuclid: Bool
    @Binding var dlDivEuclid: Double
    @Binding var dlSyncBBD: Bool
    @Binding var dlDivBBD: Double
    @Binding var dlSyncPitch: Bool
    @Binding var dlDivPitch: Double
    let bpm: Double
    let pushDelayState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: dlSyncEuclid) { pushDelayState() }
            .onChange(of: dlDivEuclid) { pushDelayState() }
            .onChange(of: dlSyncBBD) { pushDelayState() }
            .onChange(of: dlDivBBD) { pushDelayState() }
            .onChange(of: dlSyncPitch) { pushDelayState() }
            .onChange(of: dlDivPitch) { pushDelayState() }
            .onChange(of: bpm) { pushDelayState() }
    }
}

private struct DelayObserverB: ViewModifier {
    @Binding var dlDrive: Double
    @Binding var dlTone: Double
    @Binding var dlLfoRate: Double
    @Binding var dlLfoDepth: Double
    @Binding var dlChip: Double
    @Binding var dlBands: Double
    @Binding var dlBase: Double
    @Binding var dlSpread: Double
    @Binding var dlTilt: Double
    @Binding var dlShift: Double
    @Binding var dlGrain: Double
    @Binding var dlFreq: Double
    @Binding var dlPreset: Double
    @Binding var dlLoss: Double
    @Binding var dlImpedance: Double
    let pushDelayState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: dlDrive) { pushDelayState() }
            .onChange(of: dlTone) { pushDelayState() }
            .onChange(of: dlLfoRate) { pushDelayState() }
            .onChange(of: dlLfoDepth) { pushDelayState() }
            .onChange(of: dlChip) { pushDelayState() }
            .onChange(of: dlBands) { pushDelayState() }
            .onChange(of: dlBase) { pushDelayState() }
            .onChange(of: dlSpread) { pushDelayState() }
            .onChange(of: dlTilt) { pushDelayState() }
            .onChange(of: dlShift) { pushDelayState() }
            .onChange(of: dlGrain) { pushDelayState() }
            .onChange(of: dlFreq) { pushDelayState() }
            .onChange(of: dlPreset) { pushDelayState() }
            .onChange(of: dlLoss) { pushDelayState() }
            .onChange(of: dlImpedance) { pushDelayState() }
    }
}

// MARK: - Reverb onChange helpers

private struct ReverbObserverA: ViewModifier {
    @Binding var reverbType: Double
    @Binding var rvSize: Double
    @Binding var rvPredelay: Double
    @Binding var rvDecay: Double
    @Binding var rvDamping: Double
    @Binding var rvDiffusion: Double
    @Binding var rvLowCut: Double
    @Binding var rvHighCut: Double
    @Binding var rvMix: Double
    let pushReverbState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: reverbType) { pushReverbState() }
            .onChange(of: rvSize) { pushReverbState() }
            .onChange(of: rvPredelay) { pushReverbState() }
            .onChange(of: rvDecay) { pushReverbState() }
            .onChange(of: rvDamping) { pushReverbState() }
            .onChange(of: rvDiffusion) { pushReverbState() }
            .onChange(of: rvLowCut) { pushReverbState() }
            .onChange(of: rvHighCut) { pushReverbState() }
            .onChange(of: rvMix) { pushReverbState() }
    }
}

private struct ReverbObserverB: ViewModifier {
    @Binding var rvTension: Double
    @Binding var rvBounce: Double
    @Binding var rvTone: Double
    @Binding var rvDrive: Double
    @Binding var rvMod: Double
    @Binding var rvDensity: Double
    @Binding var rvGrain: Double
    @Binding var rvPitch: Double
    @Binding var rvSpread: Double
    @Binding var rvModes: Double
    @Binding var rvInharm: Double
    let pushReverbState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: rvTension) { pushReverbState() }
            .onChange(of: rvBounce) { pushReverbState() }
            .onChange(of: rvTone) { pushReverbState() }
            .onChange(of: rvDrive) { pushReverbState() }
            .onChange(of: rvMod) { pushReverbState() }
            .onChange(of: rvDensity) { pushReverbState() }
            .onChange(of: rvGrain) { pushReverbState() }
            .onChange(of: rvPitch) { pushReverbState() }
            .onChange(of: rvSpread) { pushReverbState() }
            .onChange(of: rvModes) { pushReverbState() }
            .onChange(of: rvInharm) { pushReverbState() }
    }
}

// MARK: - Analog onChange helpers

private struct TapeObserver: ViewModifier {
    @Binding var tapeBypass: Bool
    @Binding var tapeDrive: Double
    @Binding var tapeSatA: Double
    @Binding var tapeSatK: Double
    @Binding var tapeHeadBump: Double
    @Binding var tapeWow: Double
    @Binding var tapeFlutter: Double
    @Binding var tapeNoise: Double
    @Binding var tapeMix: Double
    @Binding var tapeSpeed: Double
    let pushAnalogState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: tapeBypass) { pushAnalogState() }
            .onChange(of: tapeDrive) { pushAnalogState() }
            .onChange(of: tapeSatA) { pushAnalogState() }
            .onChange(of: tapeSatK) { pushAnalogState() }
            .onChange(of: tapeHeadBump) { pushAnalogState() }
            .onChange(of: tapeWow) { pushAnalogState() }
            .onChange(of: tapeFlutter) { pushAnalogState() }
            .onChange(of: tapeNoise) { pushAnalogState() }
            .onChange(of: tapeMix) { pushAnalogState() }
            .onChange(of: tapeSpeed) { pushAnalogState() }
    }
}

private struct XformObserver: ViewModifier {
    @Binding var xformBypass: Bool
    @Binding var xformDrive: Double
    @Binding var xformSat: Double
    @Binding var xformHP: Double
    @Binding var xformResonance: Double
    @Binding var xformHarmonic: Double
    @Binding var xformFluxLeak: Double
    @Binding var xformMix: Double
    @Binding var xformCore: Double
    let pushAnalogState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: xformBypass) { pushAnalogState() }
            .onChange(of: xformDrive) { pushAnalogState() }
            .onChange(of: xformSat) { pushAnalogState() }
            .onChange(of: xformHP) { pushAnalogState() }
            .onChange(of: xformResonance) { pushAnalogState() }
            .onChange(of: xformHarmonic) { pushAnalogState() }
            .onChange(of: xformFluxLeak) { pushAnalogState() }
            .onChange(of: xformMix) { pushAnalogState() }
            .onChange(of: xformCore) { pushAnalogState() }
    }
}

private struct ValveObserver: ViewModifier {
    @Binding var valveBypass: Bool
    @Binding var valveDrive: Double
    @Binding var valveBias: Double
    @Binding var valveSagAmt: Double
    @Binding var valveSagAtk: Double
    @Binding var valveSagRel: Double
    @Binding var valveEven: Double
    @Binding var valveOutGain: Double
    @Binding var valveMix: Double
    @Binding var valveTube: Double
    let pushAnalogState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: valveBypass) { pushAnalogState() }
            .onChange(of: valveDrive) { pushAnalogState() }
            .onChange(of: valveBias) { pushAnalogState() }
            .onChange(of: valveSagAmt) { pushAnalogState() }
            .onChange(of: valveSagAtk) { pushAnalogState() }
            .onChange(of: valveSagRel) { pushAnalogState() }
            .onChange(of: valveEven) { pushAnalogState() }
            .onChange(of: valveOutGain) { pushAnalogState() }
            .onChange(of: valveMix) { pushAnalogState() }
            .onChange(of: valveTube) { pushAnalogState() }
    }
}

private struct BusObserver: ViewModifier {
    @Binding var busBypass: Bool
    @Binding var busSlew: Double
    @Binding var busChannels: Double
    @Binding var busDrive: Double
    @Binding var busAsym: Double
    @Binding var busDensity: Double
    @Binding var busAirFreq: Double
    @Binding var busAirGain: Double
    @Binding var busMix: Double
    let pushAnalogState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: busBypass) { pushAnalogState() }
            .onChange(of: busSlew) { pushAnalogState() }
            .onChange(of: busChannels) { pushAnalogState() }
            .onChange(of: busDrive) { pushAnalogState() }
            .onChange(of: busAsym) { pushAnalogState() }
            .onChange(of: busDensity) { pushAnalogState() }
            .onChange(of: busAirFreq) { pushAnalogState() }
            .onChange(of: busAirGain) { pushAnalogState() }
            .onChange(of: busMix) { pushAnalogState() }
    }
}

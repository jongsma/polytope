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
    @State private var filterOn = false
    @State private var filterType: Double = 0
    @State private var filterFreq: Double = 1000
    @State private var filterRes: Double = 2.0
    @State private var crushOn = false
    @State private var crushRate: Double = 1
    @State private var crushBits: Double = 16
    @State private var stutterOn = false
    @State private var stutterLen: Double = 4

    // Delay state
    @State private var delayType: Double = 0
    @State private var dlTime: Double = 60
    @State private var dlFeedback: Double = 0.4
    @State private var dlMix: Double = 0.5
    // Euclidean
    @State private var dlSteps: Double = 16
    @State private var dlTaps: Double = 5
    @State private var dlDecay: Double = 0.75
    @State private var dlFilter: Double = 6000
    // BBD
    @State private var dlDrive: Double = 1.2
    @State private var dlTone: Double = 0.5
    @State private var dlLfoRate: Double = 0
    @State private var dlLfoDepth: Double = 0
    @State private var dlChip: Double = 0
    // Per-Band
    @State private var dlBands: Double = 3
    @State private var dlBase: Double = 80
    @State private var dlSpread: Double = 120
    @State private var dlTilt: Double = 0.85
    // Pitch-Shift
    @State private var dlShift: Double = 7
    @State private var dlGrain: Double = 60
    // Waveguide
    @State private var dlFreq: Double = 440
    @State private var dlPreset: Double = 1
    @State private var dlLoss: Double = 0.93  // ~1 sec decay
    @State private var dlImpedance: Double = 2.0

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
    @State private var reverbType: Double = 0
    @State private var rvSize: Double = 1.0
    @State private var rvPredelay: Double = 12
    @State private var rvDecay: Double = 2.5
    @State private var rvDamping: Double = 0.4
    @State private var rvDiffusion: Double = 0.65
    @State private var rvLowCut: Double = 80
    @State private var rvHighCut: Double = 8000
    @State private var rvMix: Double = 0.3
    @State private var rvTension: Double = 0.5
    @State private var rvBounce: Double = 0.3
    @State private var rvTone: Double = 0.55
    @State private var rvDrive: Double = 1.2
    @State private var rvMod: Double = 0.2
    @State private var rvDensity: Double = 0.6
    @State private var rvGrain: Double = 120
    @State private var rvPitch: Double = 0
    @State private var rvSpread: Double = 0.7
    @State private var rvModes: Double = 0
    @State private var rvInharm: Double = 0.3

    // Delay BPM sync state
    @State private var dlSyncEuclid: Bool = false
    @State private var dlDivEuclid: Double = 5   // default 1/8
    @State private var dlSyncBBD: Bool = false
    @State private var dlDivBBD: Double = 5
    @State private var dlSyncPitch: Bool = false
    @State private var dlDivPitch: Double = 5

    private var color: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        panelContent
            .onChange(of: filterFreq) { pushState() }
            .onChange(of: filterRes) { pushState() }
            .onChange(of: filterType) { pushState() }
            .onChange(of: crushRate) { pushState() }
            .onChange(of: crushBits) { pushState() }
            .onChange(of: stutterLen) { pushState() }
            .modifier(DelayObserverA(
                delayType: $delayType, dlTime: $dlTime, dlFeedback: $dlFeedback,
                dlMix: $dlMix, dlSteps: $dlSteps, dlTaps: $dlTaps,
                dlDecay: $dlDecay, dlFilter: $dlFilter,
                pushDelayState: pushDelayState))
            .modifier(DelayObserverB(
                dlDrive: $dlDrive, dlTone: $dlTone,
                dlLfoRate: $dlLfoRate, dlLfoDepth: $dlLfoDepth,
                dlChip: $dlChip, dlBands: $dlBands,
                dlBase: $dlBase, dlSpread: $dlSpread, dlTilt: $dlTilt,
                dlShift: $dlShift, dlGrain: $dlGrain, dlFreq: $dlFreq,
                dlPreset: $dlPreset, dlLoss: $dlLoss, dlImpedance: $dlImpedance,
                pushDelayState: pushDelayState))
            .modifier(DelayObserverC(
                dlSyncEuclid: $dlSyncEuclid, dlDivEuclid: $dlDivEuclid,
                dlSyncBBD: $dlSyncBBD, dlDivBBD: $dlDivBBD,
                dlSyncPitch: $dlSyncPitch, dlDivPitch: $dlDivPitch,
                bpm: patternView.bpm,
                pushDelayState: pushDelayState))
            .modifier(ReverbObserverA(
                reverbType: $reverbType, rvSize: $rvSize, rvPredelay: $rvPredelay,
                rvDecay: $rvDecay, rvDamping: $rvDamping, rvDiffusion: $rvDiffusion,
                rvLowCut: $rvLowCut, rvHighCut: $rvHighCut, rvMix: $rvMix,
                pushReverbState: pushReverbState))
            .modifier(ReverbObserverB(
                rvTension: $rvTension, rvBounce: $rvBounce, rvTone: $rvTone,
                rvDrive: $rvDrive, rvMod: $rvMod,
                rvDensity: $rvDensity, rvGrain: $rvGrain, rvPitch: $rvPitch,
                rvSpread: $rvSpread, rvModes: $rvModes, rvInharm: $rvInharm,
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
        VStack(spacing: 12) {
            modeToggleBar
            ScrollView(.horizontal, showsIndicators: true) {
                fxScrollContent
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    private var modeToggleBar: some View {
        HStack {
            Button {
                showMaster = false
            } label: {
                Text("TRACK")
                    .font(GroovyTheme.mono(12, weight: .bold))
                    .foregroundStyle(!showMaster ? GroovyTheme.base : GroovyTheme.overlay1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(!showMaster ? color : Color.clear))
            }
            .buttonStyle(.plain)

            Button {
                showMaster = true
            } label: {
                Text("MASTER")
                    .font(GroovyTheme.mono(12, weight: .bold))
                    .foregroundStyle(showMaster ? GroovyTheme.base : GroovyTheme.overlay1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(showMaster ? GroovyTheme.accent : Color.clear))
            }
            .buttonStyle(.plain)

            Spacer()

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
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(masterBypass ? GroovyTheme.destructive : GroovyTheme.overlay0)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(masterBypass ? GroovyTheme.surface0 : Color.clear))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var fxScrollContent: some View {
        HStack(spacing: 24) {
            filterSection
            Divider().frame(height: 60)
            crushSection
            Divider().frame(height: 60)
            stutterSection
            if !showMaster {
                Divider().frame(height: 60)
                delaySection
            }
            if !showMaster {
                Divider().frame(height: 60)
                reverbSection
            }
            if showMaster {
                Divider().frame(height: 60)
                DynamicsPanel(chain: masterBusChain, onChanged: onDynamicsChanged)
                Divider().frame(height: 60)
                tapeSection
                Divider().frame(height: 60)
                xformSection
                Divider().frame(height: 60)
                valveSection
                Divider().frame(height: 60)
                busSection
            }
        }
    }

    @ViewBuilder
    private var filterSection: some View {
        VStack(spacing: 8) {
            Button {
                filterOn.toggle()
                pushState()
            } label: {
                Text("FILTER")
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(filterOn ? GroovyTheme.base : GroovyTheme.overlay1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(filterOn ? color : GroovyTheme.surface0))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                KnobView(label: "FREQ", value: $filterFreq, range: 20...20000, color: color, curve: 2.0)
                KnobView(label: "RES", value: $filterRes, range: 0.5...20, color: color)

                VStack(spacing: 6) {
                    Menu {
                        Button { filterType = 0; pushState() } label: {
                            HStack {
                                Text("Lowpass")
                                if Int(filterType) == 0 { Image(systemName: "checkmark") }
                            }
                        }
                        Button { filterType = 1; pushState() } label: {
                            HStack {
                                Text("Highpass")
                                if Int(filterType) == 1 { Image(systemName: "checkmark") }
                            }
                        }
                        Button { filterType = 2; pushState() } label: {
                            HStack {
                                Text("Bandpass")
                                if Int(filterType) == 2 { Image(systemName: "checkmark") }
                            }
                        }
                    } label: {
                        Text(["LP", "HP", "BP"][Int(filterType)])
                            .font(GroovyTheme.mono(11, weight: .semibold))
                            .foregroundStyle(GroovyTheme.text)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(GroovyTheme.surface0)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Text("TYPE")
                        .font(GroovyTheme.mono(11, weight: .semibold))
                        .foregroundStyle(GroovyTheme.overlay1)
                }
            }
        }
    }

    @ViewBuilder
    private var crushSection: some View {
        VStack(spacing: 8) {
            Button {
                crushOn.toggle()
                pushState()
            } label: {
                Text("CRUSH")
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(crushOn ? GroovyTheme.base : GroovyTheme.overlay1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(crushOn ? color : GroovyTheme.surface0))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                KnobView(label: "RATE", value: $crushRate, range: 1...44, color: color)
                KnobView(label: "BITS", value: $crushBits, range: 1...16, color: color)
            }
        }
    }

    @ViewBuilder
    private var stutterSection: some View {
        VStack(spacing: 8) {
            Button {
                stutterOn.toggle()
                pushState()
            } label: {
                Text("STUTTER")
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(stutterOn ? GroovyTheme.base : GroovyTheme.overlay1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(stutterOn ? color : GroovyTheme.surface0))
            }
            .buttonStyle(.plain)

            KnobView(label: "LEN", value: $stutterLen, range: 1...16, color: color)
        }
    }

    @ViewBuilder
    private var delaySection: some View {
        VStack(spacing: 8) {
            Menu {
                Button { delayType = 0; pushDelayState() } label: {
                    HStack { Text("Off"); if Int(delayType) == 0 { Image(systemName: "checkmark") } }
                }
                Button { delayType = 1; pushDelayState() } label: {
                    HStack { Text("Euclidean"); if Int(delayType) == 1 { Image(systemName: "checkmark") } }
                }
                Button { delayType = 2; pushDelayState() } label: {
                    HStack { Text("BBD"); if Int(delayType) == 2 { Image(systemName: "checkmark") } }
                }
                Button { delayType = 3; pushDelayState() } label: {
                    HStack { Text("Per-Band"); if Int(delayType) == 3 { Image(systemName: "checkmark") } }
                }
                Button { delayType = 4; pushDelayState() } label: {
                    HStack { Text("Pitch-Shift"); if Int(delayType) == 4 { Image(systemName: "checkmark") } }
                }
                Button { delayType = 5; pushDelayState() } label: {
                    HStack { Text("Waveguide"); if Int(delayType) == 5 { Image(systemName: "checkmark") } }
                }
            } label: {
                Text(["DELAY", "EUCLID", "BBD", "BAND", "PITCH", "WGUIDE"][Int(delayType)])
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(Int(delayType) > 0 ? GroovyTheme.base : GroovyTheme.overlay1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Int(delayType) > 0 ? color : GroovyTheme.surface0))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if Int(delayType) > 0 {
                HStack(spacing: 12) {
                    delayKnobs
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var delayKnobs: some View {
        let dt = Int(delayType)
        switch dt {
        case 1: // Euclidean
            KnobView(label: "STEPS", value: $dlSteps, range: 4...32, color: color)
            KnobView(label: "TAPS", value: $dlTaps, range: 1...16, color: color)
            euclidTimeControl
            KnobView(label: "FDBK", value: $dlFeedback, range: 0...0.9, color: color)
            KnobView(label: "DECAY", value: $dlDecay, range: 0.3...1, color: color)
            KnobView(label: "FILTER", value: $dlFilter, range: 500...18000, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $dlMix, range: 0...1, color: color)
        case 2: // BBD
            bbdTimeControl
            KnobView(label: "FDBK", value: $dlFeedback, range: 0...0.9, color: color)
            KnobView(label: "DRIVE", value: $dlDrive, range: 0.5...3, color: color)
            KnobView(label: "TONE", value: $dlTone, range: 0...1, color: color)
            KnobView(label: "LFO RT", value: $dlLfoRate, range: 0...10, color: color)
            KnobView(label: "LFO DP", value: $dlLfoDepth, range: 0...0.5, color: color)
            chipMenu
            KnobView(label: "MIX", value: $dlMix, range: 0...1, color: color)
        case 3: // Per-Band
            bandsMenu
            KnobView(label: "BASE", value: $dlBase, range: 10...1000, color: color, curve: 2.0)
            KnobView(label: "SPREAD", value: $dlSpread, range: 0...500, color: color)
            KnobView(label: "FDBK", value: $dlFeedback, range: 0...0.85, color: color)
            KnobView(label: "TILT", value: $dlTilt, range: 0.5...1.5, color: color)
            KnobView(label: "FILTER", value: $dlFilter, range: 500...18000, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $dlMix, range: 0...1, color: color)
        case 4: // Pitch-Shift
            pitchTimeControl
            shiftMenu
            KnobView(label: "FDBK", value: $dlFeedback, range: 0...0.85, color: color)
            KnobView(label: "GRAIN", value: $dlGrain, range: 20...120, color: color)
            KnobView(label: "FILTER", value: $dlFilter, range: 1000...20000, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $dlMix, range: 0...1, color: color)
        case 5: // Waveguide
            KnobView(label: "FREQ", value: $dlFreq, range: 40...2000, color: color, curve: 2.0)
            presetMenu
            KnobView(label: "DECAY", value: $dlLoss, range: 0.8...0.9999, color: color)
            KnobView(label: "IMPED", value: $dlImpedance, range: 1...4, color: color)
            KnobView(label: "DRIVE", value: $dlDrive, range: 0.5...3, color: color)
            KnobView(label: "MIX", value: $dlMix, range: 0...1, color: color)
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
                .font(GroovyTheme.mono(9, weight: .bold))
                .foregroundStyle(isOn.wrappedValue ? GroovyTheme.base : GroovyTheme.overlay1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 3)
                    .fill(isOn.wrappedValue ? color : GroovyTheme.surface0))
        }
        .buttonStyle(.plain)
    }

    private var euclidTimeControl: some View {
        HStack(spacing: 4) {
            if dlSyncEuclid {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(dlDivEuclid), bpm: patternView.bpm),
                    value: $dlDivEuclid,
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: $dlTime, range: 10...250, color: color)
            }
            syncToggle(isOn: $dlSyncEuclid)
        }
    }

    private var bbdTimeControl: some View {
        HStack(spacing: 4) {
            if dlSyncBBD {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(dlDivBBD), bpm: patternView.bpm),
                    value: $dlDivBBD,
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: $dlTime, range: 10...1365, color: color, curve: 2.0)
            }
            syncToggle(isOn: $dlSyncBBD)
        }
    }

    private var pitchTimeControl: some View {
        HStack(spacing: 4) {
            if dlSyncPitch {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(dlDivPitch), bpm: patternView.bpm),
                    value: $dlDivPitch,
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color
                )
            } else {
                KnobView(label: "TIME", value: $dlTime, range: 10...2000, color: color, curve: 2.0)
            }
            syncToggle(isOn: $dlSyncPitch)
        }
    }

    private var chipMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(Array(["MN3005", "MN3205", "SAD1024", "PT2399"].enumerated()), id: \.offset) { idx, name in
                    Button { dlChip = Double(idx); pushDelayState() } label: {
                        HStack { Text(name); if Int(dlChip) == idx { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text(["MN3005", "MN3205", "SAD1024", "PT2399"][Int(dlChip)])
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(GroovyTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Text("CHIP")
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
        }
    }

    private var bandsMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(2...4, id: \.self) { n in
                    Button { dlBands = Double(n); pushDelayState() } label: {
                        HStack { Text("\(n)"); if Int(dlBands) == n { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text("\(Int(dlBands))")
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(GroovyTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Text("BANDS")
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
        }
    }

    private var shiftMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(-24...24, id: \.self) { st in
                    Button { dlShift = Double(st); pushDelayState() } label: {
                        HStack { Text("\(st > 0 ? "+" : "")\(st) st"); if Int(dlShift) == st { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text("\(Int(dlShift) > 0 ? "+" : "")\(Int(dlShift)) st")
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(GroovyTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Text("SHIFT")
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
        }
    }

    private var presetMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(Array(["Unison", "Fifth", "Metal", "Custom"].enumerated()), id: \.offset) { idx, name in
                    Button { dlPreset = Double(idx); pushDelayState() } label: {
                        HStack { Text(name); if Int(dlPreset) == idx { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text(["Unison", "Fifth", "Metal", "Custom"][Int(dlPreset)])
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(GroovyTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Text("PRESET")
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
        }
    }

    private func pushDelayState() {
        let dt = Int(delayType)
        var params: [String: Double] = ["dl_mix": dlMix]
        switch dt {
        case 1:
            params["dl_steps"] = dlSteps; params["dl_taps"] = dlTaps
            params["dl_time"] = dlSyncEuclid
                ? DelayDivision.msAt(index: Int(dlDivEuclid), bpm: patternView.bpm)
                : dlTime
            params["dl_feedback"] = dlFeedback
            params["dl_decay"] = dlDecay; params["dl_filter"] = dlFilter
        case 2:
            params["dl_time"] = dlSyncBBD
                ? DelayDivision.msAt(index: Int(dlDivBBD), bpm: patternView.bpm)
                : dlTime
            params["dl_feedback"] = dlFeedback
            params["dl_drive"] = dlDrive; params["dl_tone"] = dlTone
            params["dl_lfo_rate"] = dlLfoRate; params["dl_lfo_depth"] = dlLfoDepth
            params["dl_chip"] = dlChip
        case 3:
            params["dl_bands"] = dlBands; params["dl_base"] = dlBase
            params["dl_spread"] = dlSpread; params["dl_feedback"] = dlFeedback
            params["dl_tilt"] = dlTilt; params["dl_filter"] = dlFilter
        case 4:
            params["dl_time"] = dlSyncPitch
                ? DelayDivision.msAt(index: Int(dlDivPitch), bpm: patternView.bpm)
                : dlTime
            params["dl_shift"] = dlShift
            params["dl_feedback"] = dlFeedback; params["dl_grain"] = dlGrain
            params["dl_filter"] = dlFilter
        case 5:
            params["dl_freq"] = dlFreq; params["dl_preset"] = dlPreset
            params["dl_loss"] = dlLoss; params["dl_feedback"] = dlFeedback
            params["dl_impedance"] = dlImpedance; params["dl_drive"] = dlDrive
        default: break
        }
        onDelayChanged(trackIndex, dt, params)
    }

    @ViewBuilder
    private var reverbSection: some View {
        VStack(spacing: 8) {
            Menu {
                Button { reverbType = 0; pushReverbState() } label: {
                    HStack { Text("Off"); if Int(reverbType) == 0 { Image(systemName: "checkmark") } }
                }
                Button { reverbType = 1; pushReverbState() } label: {
                    HStack { Text("FDN"); if Int(reverbType) == 1 { Image(systemName: "checkmark") } }
                }
                Button { reverbType = 2; pushReverbState() } label: {
                    HStack { Text("Spring"); if Int(reverbType) == 2 { Image(systemName: "checkmark") } }
                }
                Button { reverbType = 3; pushReverbState() } label: {
                    HStack { Text("Diffusion"); if Int(reverbType) == 3 { Image(systemName: "checkmark") } }
                }
                Button { reverbType = 4; pushReverbState() } label: {
                    HStack { Text("Granular"); if Int(reverbType) == 4 { Image(systemName: "checkmark") } }
                }
                Button { reverbType = 5; pushReverbState() } label: {
                    HStack { Text("Plate"); if Int(reverbType) == 5 { Image(systemName: "checkmark") } }
                }
                Button { reverbType = 6; pushReverbState() } label: {
                    HStack { Text("Modal"); if Int(reverbType) == 6 { Image(systemName: "checkmark") } }
                }
            } label: {
                Text(["REVERB", "FDN", "SPRING", "DIFF", "GRAIN", "PLATE", "MODAL"][Int(reverbType)])
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(Int(reverbType) > 0 ? GroovyTheme.base : GroovyTheme.overlay1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Int(reverbType) > 0 ? color : GroovyTheme.surface0))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if Int(reverbType) > 0 {
                HStack(spacing: 12) {
                    reverbKnobs
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var reverbKnobs: some View {
        let rt = Int(reverbType)
        switch rt {
        case 1: // FDN
            KnobView(label: "SIZE", value: $rvSize, range: 0.1...3.0, color: color)
            KnobView(label: "PREDLY", value: $rvPredelay, range: 0...100, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.1...20, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "DIFF", value: $rvDiffusion, range: 0...1, color: color)
            KnobView(label: "LOCUT", value: $rvLowCut, range: 20...500, color: color, curve: 2.0)
            KnobView(label: "HICUT", value: $rvHighCut, range: 1000...20000, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 2: // Spring
            KnobView(label: "TENS", value: $rvTension, range: 0...1, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.5...8, color: color, curve: 2.0)
            KnobView(label: "BOUNCE", value: $rvBounce, range: 0...1, color: color)
            KnobView(label: "TONE", value: $rvTone, range: 0...1, color: color)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "DRIVE", value: $rvDrive, range: 0.5...3, color: color)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 3: // Diffusion
            KnobView(label: "SIZE", value: $rvSize, range: 0.2...2.0, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.3...8, color: color, curve: 2.0)
            KnobView(label: "DIFF", value: $rvDiffusion, range: 0...1, color: color)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "MOD", value: $rvMod, range: 0...1, color: color)
            KnobView(label: "LOCUT", value: $rvLowCut, range: 20...500, color: color, curve: 2.0)
            KnobView(label: "HICUT", value: $rvHighCut, range: 1000...20000, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 4: // Granular
            KnobView(label: "SIZE", value: $rvSize, range: 0.1...4.0, color: color)
            KnobView(label: "DENS", value: $rvDensity, range: 0...1, color: color)
            KnobView(label: "GRAIN", value: $rvGrain, range: 20...500, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.5...10, color: color, curve: 2.0)
            KnobView(label: "PITCH", value: $rvPitch, range: -12...12, color: color)
            KnobView(label: "SPRD", value: $rvSpread, range: 0...1, color: color)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 5: // Plate
            KnobView(label: "SIZE", value: $rvSize, range: 0.3...2.0, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.3...10, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "DIFF", value: $rvDiffusion, range: 0...1, color: color)
            KnobView(label: "MOD", value: $rvMod, range: 0...1, color: color)
            KnobView(label: "LOCUT", value: $rvLowCut, range: 20...500, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 6: // Modal
            KnobView(label: "DECAY", value: $rvDecay, range: 0.3...10, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "TONE", value: $rvTone, range: 20...4000, color: color, curve: 2.0)
            modesMenu
            KnobView(label: "INHRM", value: $rvInharm, range: 0...1, color: color)
            KnobView(label: "DRIVE", value: $rvDrive, range: 0.5...3, color: color)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        default:
            EmptyView()
        }
    }

    private var modesMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(Array(["Bell", "Bar", "Plate", "Cymbal", "Custom"].enumerated()), id: \.offset) { idx, name in
                    Button { rvModes = Double(idx); pushReverbState() } label: {
                        HStack { Text(name); if Int(rvModes) == idx { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text(["Bell", "Bar", "Plate", "Cymbal", "Custom"][Int(rvModes)])
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(GroovyTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Text("MODES")
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
        }
    }

    private func pushReverbState() {
        let rt = Int(reverbType)
        var params: [String: Double] = ["rv_mix": rvMix]
        switch rt {
        case 1:
            params["rv_size"] = rvSize; params["rv_predelay"] = rvPredelay
            params["rv_decay"] = rvDecay; params["rv_damping"] = rvDamping
            params["rv_diffusion"] = rvDiffusion
            params["rv_low_cut"] = rvLowCut; params["rv_high_cut"] = rvHighCut
        case 2:
            params["rv_tension"] = rvTension; params["rv_decay"] = rvDecay
            params["rv_bounce"] = rvBounce; params["rv_tone"] = rvTone
            params["rv_damping"] = rvDamping; params["rv_drive"] = rvDrive
        case 3:
            params["rv_size"] = rvSize; params["rv_decay"] = rvDecay
            params["rv_diffusion"] = rvDiffusion; params["rv_damping"] = rvDamping
            params["rv_mod"] = rvMod
            params["rv_low_cut"] = rvLowCut; params["rv_high_cut"] = rvHighCut
        case 4:
            params["rv_size"] = rvSize; params["rv_density"] = rvDensity
            params["rv_grain"] = rvGrain; params["rv_decay"] = rvDecay
            params["rv_pitch"] = rvPitch; params["rv_spread"] = rvSpread
        case 5:
            params["rv_size"] = rvSize; params["rv_decay"] = rvDecay
            params["rv_damping"] = rvDamping; params["rv_diffusion"] = rvDiffusion
            params["rv_mod"] = rvMod; params["rv_low_cut"] = rvLowCut
        case 6:
            params["rv_decay"] = rvDecay; params["rv_damping"] = rvDamping
            params["rv_tone"] = rvTone; params["rv_modes"] = rvModes
            params["rv_inharm"] = rvInharm; params["rv_drive"] = rvDrive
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
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(tapeBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(tapeBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                KnobView(label: "DRIVE", value: $tapeDrive, range: 0.5...4, color: GroovyTheme.accent)
                tapeSpeedMenu
                KnobView(label: "SAT A", value: $tapeSatA, range: 0.1...2, color: GroovyTheme.accent, curve: 2.0)
                KnobView(label: "SAT K", value: $tapeSatK, range: 0.1...5, color: GroovyTheme.accent, curve: 2.0)
                KnobView(label: "HEAD", value: $tapeHeadBump, range: 0...8, color: GroovyTheme.accent)
                KnobView(label: "WOW", value: $tapeWow, range: 0...0.02, color: GroovyTheme.accent)
                KnobView(label: "FLUT", value: $tapeFlutter, range: 0...0.01, color: GroovyTheme.accent)
                KnobView(label: "NOISE", value: $tapeNoise, range: 0...0.05, color: GroovyTheme.accent)
                KnobView(label: "MIX", value: $tapeMix, range: 0...1, color: GroovyTheme.accent)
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
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(GroovyTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Text("SPEED")
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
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
                Text(xformBypass ? "XFORM OFF" : "XFORM")
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(xformBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(xformBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                KnobView(label: "DRIVE", value: $xformDrive, range: 0.5...4, color: GroovyTheme.accent)
                KnobView(label: "SAT", value: $xformSat, range: 0...1, color: GroovyTheme.accent)
                KnobView(label: "HP", value: $xformHP, range: 10...120, color: GroovyTheme.accent)
                KnobView(label: "RESO", value: $xformResonance, range: 0...0.3, color: GroovyTheme.accent)
                KnobView(label: "HARM", value: $xformHarmonic, range: 0...1, color: GroovyTheme.accent)
                KnobView(label: "LEAK", value: $xformFluxLeak, range: 0...0.05, color: GroovyTheme.accent)
                KnobView(label: "MIX", value: $xformMix, range: 0...1, color: GroovyTheme.accent)
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var valveSection: some View {
        VStack(spacing: 8) {
            Button {
                valveBypass.toggle()
                pushAnalogState()
            } label: {
                Text(valveBypass ? "VALVE OFF" : "VALVE")
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(valveBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(valveBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                KnobView(label: "DRIVE", value: $valveDrive, range: 0.5...6, color: GroovyTheme.accent)
                KnobView(label: "BIAS", value: $valveBias, range: 0.3...0.8, color: GroovyTheme.accent)
                KnobView(label: "SAG", value: $valveSagAmt, range: 0...1, color: GroovyTheme.accent)
                KnobView(label: "SAG ATK", value: $valveSagAtk, range: 1...50, color: GroovyTheme.accent)
                KnobView(label: "SAG REL", value: $valveSagRel, range: 50...1000, color: GroovyTheme.accent)
                KnobView(label: "EVEN", value: $valveEven, range: 0...1, color: GroovyTheme.accent)
                KnobView(label: "OUT", value: $valveOutGain, range: 0.1...2, color: GroovyTheme.accent)
                KnobView(label: "MIX", value: $valveMix, range: 0...1, color: GroovyTheme.accent)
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
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(busBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(busBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                KnobView(label: "SLEW", value: $busSlew, range: 0.85...1, color: GroovyTheme.accent)
                KnobView(label: "CH", value: $busChannels, range: 8...64, color: GroovyTheme.accent)
                KnobView(label: "DRIVE", value: $busDrive, range: 1...1.3, color: GroovyTheme.accent)
                KnobView(label: "ASYM", value: $busAsym, range: 0...0.3, color: GroovyTheme.accent)
                KnobView(label: "DENS", value: $busDensity, range: 0...0.02, color: GroovyTheme.accent)
                KnobView(label: "AIR FQ", value: $busAirFreq, range: 8000...20000, color: GroovyTheme.accent)
                KnobView(label: "AIR DB", value: $busAirGain, range: -3...6, color: GroovyTheme.accent)
                KnobView(label: "MIX", value: $busMix, range: 0...1, color: GroovyTheme.accent)
            }
        }
        .fixedSize()
    }

    private func pushState() {
        var state = FXState()
        state.filterOn = filterOn
        state.filterType = Int(filterType)
        state.filterFreq = Float(filterFreq)
        state.filterRes = Float(filterRes)
        state.recalculateFilter(sampleRate: Float(Const.sampleRate))
        state.crushOn = crushOn
        state.crushRate = Int(crushRate)
        state.crushBits = Int(crushBits)
        state.stutterOn = stutterOn
        state.stutterLen = Int(stutterLen)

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

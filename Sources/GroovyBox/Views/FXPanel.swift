import SwiftUI

struct FXPanel: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    let onFXChanged: (Int, FXState) -> Void
    let onMasterFXChanged: (FXState) -> Void
    let onDynamicsChanged: ([String: Double]) -> Void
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

    private var color: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        VStack(spacing: 12) {
            // Master/Track toggle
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

                // Master bypass -- kills all master FX at once
                Button {
                    masterBypass.toggle()
                    if masterBypass {
                        var empty = FXState()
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

            // FX Controls
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 24) {
                    // Filter section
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

                    Divider().frame(height: 60)

                    // Crusher section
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

                    Divider().frame(height: 60)

                    // Stutter section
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

                    // Dynamics section (master only)
                    if showMaster {
                        Divider().frame(height: 60)

                        DynamicsPanel(chain: masterBusChain, onChanged: onDynamicsChanged)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
        }
        .onChange(of: filterFreq) { pushState() }
        .onChange(of: filterRes) { pushState() }
        .onChange(of: filterType) { pushState() }
        .onChange(of: crushRate) { pushState() }
        .onChange(of: crushBits) { pushState() }
        .onChange(of: stutterLen) { pushState() }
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

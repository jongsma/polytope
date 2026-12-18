import Combine
import SwiftUI

/// Pure value mirror of `DynamicsPanel`'s `@State` knobs.  Exists so the
/// hydration mapping (engine param cache -> knob values) is unit-testable
/// without driving SwiftUI: `toParams()` and `init(fromParams:)` are exact
/// inverses.
///
/// Limiter-ceiling precedence (documented once, applied in `init(fromParams:)`):
///   1. `lim_ceiling` from the engine cache, if the user has ever moved the
///      ceiling knob (it then lives in `dynamicsParamsCache`);
///   2. else `defaultCeiling` -- which the caller seeds from
///      `Preferences.shared.safetyClipCeiling` (the saved safety ceiling, or
///      the factory -0.3 when unset).
/// The preference is therefore applied at most once, only when the cache has
/// no `lim_ceiling`, so it is never double-applied over a real cached value.
struct DynamicsUIState: Equatable {
    var threshold: Double = -12
    var ratio: Double = 4
    var attack: Double = 3
    var release: Double = 0
    var makeup: Double = 0
    var mix: Double = 1.0
    var ceiling: Double = -0.3
    var drive: Double = 0
    var bypassed: Bool = false

    init(defaultCeiling: Double = -0.3) {
        ceiling = defaultCeiling
    }

    /// Inverse of `toParams()`.  Missing keys keep this struct's defaults; an
    /// empty dict yields the cold-start defaults (with the caller-supplied
    /// ceiling fallback).  See the type doc for the ceiling precedence.
    init(fromParams params: [String: Double], defaultCeiling: Double = -0.3) {
        self.init(defaultCeiling: defaultCeiling)
        threshold = params["comp_threshold"] ?? threshold
        ratio     = params["comp_ratio"] ?? ratio
        attack    = params["comp_attack"] ?? attack
        release   = params["comp_release"] ?? release
        makeup    = params["comp_makeup"] ?? makeup
        mix       = params["comp_mix"] ?? mix
        ceiling   = params["lim_ceiling"] ?? ceiling
        drive     = params["lim_drive"] ?? drive
        if let bp = params["comp_bypass"] { bypassed = bp > 0.5 }
    }

    /// What the panel pushes. `lim_ceiling` goes out only when the engine
    /// already caches one or the CEILING knob left the preference default;
    /// otherwise a compressor move would cache, and a save would store, the
    /// saver's safety-clip preference as if it were a patch setting.
    func panelParams(cached: [String: Double], defaultCeiling: Double) -> [String: Double] {
        toParams(includeCeiling: cached["lim_ceiling"] != nil || ceiling != defaultCeiling)
    }

    func toParams(includeCeiling: Bool = true) -> [String: Double] {
        var params: [String: Double] = [
            "comp_threshold": threshold,
            "comp_ratio": ratio,
            "comp_attack": attack,
            "comp_release": release,
            "comp_makeup": makeup,
            "comp_mix": mix,
            "lim_ceiling": ceiling,
            "lim_drive": drive,
            "comp_bypass": bypassed ? 1 : 0
        ]
        if !includeCeiling { params["lim_ceiling"] = nil }
        return params
    }
}

struct DynamicsPanel: View {
    /// Which halves of the panel are shown. DYNAMICS bypasses the
    /// compressor only, so the limiter is always on screen.
    enum DynamicsSection: Hashable { case compressor, limiter }

    static func sections(bypassed: Bool) -> [DynamicsSection] {
        bypassed ? [.limiter] : [.compressor, .limiter]
    }

    @State var threshold: Double = -12
    @State var ratio: Double = 4
    @State var attack: Double = 3
    @State var release: Double = 0
    @State var makeup: Double = 0
    @State var mix: Double = 1.0
    @State var ceiling: Double
    @State var drive: Double = 0
    @State var bypassed: Bool = false
    @State private var grDb: Float = 0
    @State private var limiterGrDb: Float = 0

    let chain: MasterBusChain
    let engine: SequencerEngine
    let onChanged: ([String: Double]) -> Void

    // Limiter-ceiling fallback used when the engine cache has no `lim_ceiling`
    // (cold start).  Caller seeds this from Preferences.safetyClipCeiling.
    private let defaultLimiterCeiling: Double

    init(chain: MasterBusChain,
         engine: SequencerEngine,
         defaultLimiterCeiling: Double = -0.3,
         onChanged: @escaping ([String: Double]) -> Void) {
        self.chain = chain
        self.engine = engine
        self.onChanged = onChanged
        self.defaultLimiterCeiling = defaultLimiterCeiling
        self._ceiling = State(initialValue: defaultLimiterCeiling)
    }

    private let meterTimer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private let ledCount = 12
    private let maxGR: Float = 24

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Button {
                bypassed.toggle()
                pushParams()
            } label: {
                Text("DYNAMICS")
                    .font(.mono(.callout, weight: .bold))
                    .foregroundStyle(bypassed ? Color.secondary.opacity(0.6) : .black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(
                        bypassed ? theme.crust : theme.accent))
            }
            .buttonStyle(.plain)
            .tooltip(bypassed ? "Enable the compressor (the limiter is always on)"
                      : "Bypass the compressor (the limiter stays on)")

            HStack(alignment: .top, spacing: 12) {
                ForEach(Self.sections(bypassed: bypassed), id: \.self) { section in
                    switch section {
                    case .compressor:
                        compressorGroup
                        Divider()
                    case .limiter:
                        limiterGroup
                    }
                }
            }
        }
        .fixedSize()
        .onReceive(meterTimer) { _ in
            grDb = chain.gainReductionDb
            limiterGrDb = chain.limiterGainReductionDb
        }
        .onChange(of: threshold) { pushParams() }
        .onChange(of: ratio) { pushParams() }
        .onChange(of: attack) { pushParams() }
        .onChange(of: release) { pushParams() }
        .onChange(of: makeup) { pushParams() }
        .onChange(of: mix) { pushParams() }
        .onChange(of: ceiling) { pushParams() }
        .onChange(of: drive) { pushParams() }
        .onAppear { hydrateFromEngine() }
        // A preset or session load replaces the engine's master bus while
        // this panel may be open: re-read it, or the next knob move would
        // push the previous pattern's values back.
        .onChange(of: engine.masterBusLoadGeneration) { hydrateFromEngine() }
    }

    private var compressorGroup: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("COMP")
                .font(.mono(.caption, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .rotationEffect(.degrees(-90))
                .fixedSize()
                .frame(width: 14)

            KnobView(label: "THRESH", value: $threshold,
                     range: -40...0, color: theme.accent, unit: "dB",
                     help: "Compressor threshold (dB)")
            KnobView(label: "RATIO", value: $ratio,
                     range: 1...20, color: theme.accent, unit: ":1",
                     help: "Compressor ratio (1:N)")
            KnobView(label: "ATTACK", value: $attack,
                     range: 0.1...30, color: theme.accent, unit: "ms",
                     help: "Compressor attack (ms)")
            KnobView(label: "RELEASE", value: $release,
                     range: 0...1200, color: theme.accent, unit: "ms",
                     help: "Compressor release (ms; 0 = program-dependent auto)")
            KnobView(label: "MAKEUP", value: $makeup,
                     range: 0...20, color: theme.accent, unit: "dB",
                     help: "Compressor makeup gain (dB)")
            KnobView(label: "MIX", value: $mix,
                     range: 0...1, color: theme.accent, unit: "%", valueScale: 100,
                     help: "Compressor wet/dry mix (%)")

            grMeter(value: grDb, maxDb: maxGR)
        }
    }

    private var limiterGroup: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("LIM")
                .font(.mono(.caption, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .rotationEffect(.degrees(-90))
                .fixedSize()
                .frame(width: 14)

            KnobView(label: "DRIVE", value: $drive,
                     range: 0...12, color: theme.accent, unit: "dB",
                     help: "Limiter input drive (dB) -- push signal harder into the limiter")
            KnobView(label: "CEILING", value: $ceiling,
                     range: -3...0, color: theme.accent, unit: "dB",
                     help: "Limiter output ceiling (dB)")

            grMeter(value: limiterGrDb, maxDb: 12)
        }
    }

    /// Seed the knobs from the engine's last-pushed dynamics params so a panel
    /// rebuild (tab switch / close-reopen) shows the real state, not defaults.
    /// Reads FROM the engine; the `.onChange` handlers will fire as the @State
    /// assignments land and re-push the same values via `pushParams()` -- this
    /// is idempotent because the values came from the engine cache, so the
    /// merge in `setDynamicsParams` is a no-op write of identical numbers.
    /// On a cold start the cache is empty and `DynamicsUIState(fromParams:)`
    /// returns the defaults (with the Preferences-seeded ceiling), so nothing
    /// changes and no spurious push occurs.
    private func hydrateFromEngine() {
        let s = DynamicsUIState(fromParams: engine.dynamicsParamsCache,
                                defaultCeiling: defaultLimiterCeiling)
        threshold = s.threshold
        ratio = s.ratio
        attack = s.attack
        release = s.release
        makeup = s.makeup
        mix = s.mix
        ceiling = s.ceiling
        drive = s.drive
        bypassed = s.bypassed
    }

    // GR meter: LEDs light from top down like an SSL GR needle.
    private func grMeter(value: Float, maxDb: Float) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 2) {
                ForEach(0..<ledCount, id: \.self) { i in
                    let ledDb = maxDb * Float(i + 1) / Float(ledCount)
                    let lit = value >= ledDb
                    RoundedRectangle(cornerRadius: 1)
                        .fill(lit ? ledColor(ledDb, maxDb: maxDb) : theme.crust)
                        .frame(width: 14, height: 3)
                }
            }
            Text("GR")
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
        .frame(width: 20)
    }

    private func ledColor(_ db: Float, maxDb: Float) -> Color {
        if db > maxDb * 0.75 { return theme.destructive }
        if db > maxDb * 0.42 { return .orange }
        return theme.accent
    }

    private func pushParams() {
        var s = DynamicsUIState(defaultCeiling: defaultLimiterCeiling)
        s.threshold = threshold
        s.ratio = ratio
        s.attack = attack
        s.release = release
        s.makeup = makeup
        s.mix = mix
        s.ceiling = ceiling
        s.drive = drive
        s.bypassed = bypassed
        onChanged(s.panelParams(cached: engine.dynamicsParamsCache,
                                defaultCeiling: defaultLimiterCeiling))
    }
}

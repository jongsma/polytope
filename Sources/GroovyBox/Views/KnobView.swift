import AppKit
import SwiftUI

struct KnobView: View {
    /// Standard knob slot width used across the editor. Any view that
    /// replaces a knob in a row (discrete-param menu, type chip, etc.)
    /// should constrain itself to this so the horizontal rhythm stays
    /// uniform. Circle diameter is 56pt; 4pt padding each side.
    static let slotWidth: CGFloat = 64

    let label: String
    var displayLabel: String? = nil
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color
    /// Curve exponent: 1.0 = linear, >1 = more resolution at low end (good for decay/time params)
    var curve: Double = 1.0
    /// Number of evenly spaced stop positions (for example 8 LFO sync
    /// divisions), or nil for a continuous knob. With detents, an arrow
    /// key moves exactly one stop whatever the modifier, and drags and the
    /// double-click reset snap to the nearest stop.
    var detents: Int? = nil
    /// Optional unit suffix for the auto-formatted value readout
    /// ("Hz", "ms", "dB", "%"). Ignored when an explicit `displayLabel`
    /// is provided.
    var unit: String? = nil
    /// Multiplier applied before formatting -- useful when a 0...1
    /// binding should display as 0...100 (`unit: "%"`, `valueScale: 100`).
    /// Ignored when an explicit `displayLabel` is provided.
    var valueScale: Double = 1
    /// Optional help text shown on hover under the full `label` (see
    /// `tooltipText`).
    /// Honours the user's `Preferences.tooltipsEnabled` toggle via
    /// the `.tooltip(_:)` modifier (see `Theme/Tooltip.swift`).
    var help: String? = nil
    /// Optional modulation lookup. Returns the live `ModulationLookup`
    /// for this knob (offset + bound flag), or nil if no modulation
    /// applies. When the lookup reports `bound`, the knob renders an
    /// outer-arc halo at display refresh via `TimelineView(.animation)`;
    /// unbound knobs draw statically.
    var modulationLookup: (() -> ModulationLookup?)? = nil
    /// Opt-in: VoiceOver announces `displayLabel` ("1/4", "1.00 Hz") as the
    /// value instead of a percentage. Off by default so every other knob
    /// keeps its percentage value.
    var accessibilityUsesDisplayLabel: Bool = false
    /// Opt-in: spoken label when it must differ from the visible `label`.
    var accessibilityLabelOverride: String? = nil
    /// Opt-in: spoken value when it must differ from the readout (the
    /// VELOCITY knob reads "No steps held" instead of "--").
    var accessibilityValueOverride: String? = nil
    /// Opt-in: the value a double-click resets to, instead of the middle
    /// of the range (TRACK LENGTH resets to the default track length).
    var resetValue: Double? = nil
    /// Opt-in: told `true` when a pointer drag starts and `false` when it
    /// ends, so a caller can make one drag one undo step (the VELOCITY
    /// knob). Arrow keys, VoiceOver and the double-click reset are not
    /// drags and do not call it.
    var onEditingChanged: ((Bool) -> Void)? = nil
    /// Opt-in: colour of the value readout instead of `.primary` (the PITCH
    /// FDBK readout turns `Color.pink` above 1, the runaway warning).
    var valueColor: Color? = nil
    /// Opt-in: how far the parameter label may shrink to fit the 64pt
    /// slot (ATTACK CURVE passes 0.6); 1 keeps it at full size.
    var labelMinimumScale: CGFloat = 1

    /// True when the knob must redraw at display refresh: only a target
    /// bound to a source that can fire shows the moving halo
    /// (`ModulationLookup.HaloStyle.live`). Unbound knobs, knobs with no
    /// lookup and knobs bound only to sources that are off (the static
    /// quiet ring) stay on the static path.
    static func needsLiveHalo(_ lookup: ModulationLookup?) -> Bool {
        lookup?.haloStyle == .live
    }

    /// Side of the custom keyboard focus ring. Unbound: the system look
    /// around the 56pt disc (56 + 2 * 3). Bound: encloses the 72pt halo
    /// and its glow (72 + 2 * 6).
    static func focusRingSide(bound: Bool) -> CGFloat {
        bound ? 84 : 62
    }

    /// Hover text: the full param name first (the label under the knob is
    /// one line and truncates, e.g. "PULSE D..."), then the help text.
    static func tooltipText(label: String, help: String?) -> String {
        guard let help, !help.isEmpty else { return label }
        return label + "\n" + help
    }

    /// The spoken value: the override, else the display label when the
    /// knob opts in, else a percentage.
    static func accessibilityValueText(override: String?, displayLabel: String?,
                                       normalized: Double) -> String {
        override ?? displayLabel ?? String(format: "%.0f%%", normalized * 100)
    }

    static func focusRingCornerRadius(bound: Bool) -> CGFloat {
        bound ? 12 : 6
    }

    /// Normalised trim ends of the halo arc: from the knob's own position
    /// to the modulated value (either order). Equal ends at zero offset.
    static func haloArcTrim(base: Double, offset: Double) -> (from: Double, to: Double) {
        let b = max(0, min(1, base))
        let m = max(0, min(1, b + offset))
        return (0.15 + min(b, m) * 0.7, 0.15 + max(b, m) * 0.7)
    }

    /// Offset from the ring centre of trim fraction `fraction` on a circle
    /// trimmed from 3 o'clock (clockwise on screen) and rotated 90 degrees,
    /// as the knob's own value arc is: screen angle = fraction * 360 + 90.
    static func haloPoint(fraction: Double, radius: Double) -> CGPoint {
        let theta = (fraction * 360 + 90) * .pi / 180
        return CGPoint(x: radius * cos(theta), y: radius * sin(theta))
    }

    @Environment(\.theme) private var theme
    /// The pointer drag in progress (knob or Option-drag LFO amount).
    @State private var drag: KnobDrag?
    /// True while a pointer drag is live; SwiftUI resets it on end and on
    /// cancel, so a cancelled drag (no `onEnded`) is closed in `onChange`.
    @GestureState private var dragLive = false
    /// Set by `assignableTarget` outside assign mode: an Option-drag on a
    /// bound knob edits the LFO amount through it.
    @Environment(\.knobAmountDrag) private var knobAmountDrag
    @FocusState private var isFocused: Bool

    /// True when the knob currently shows a halo, live or quiet (a bound
    /// target): the focus ring then encloses the 72pt halo.
    private var isBound: Bool { modulationLookup?()?.bound ?? false }

    /// The interactive knob disc: arc rings, drag gesture, focus, and key handlers.
    /// Extracted into its own property so the type-checker can process the
    /// modifier chain in a reasonable amount of time.
    @ViewBuilder private var knobDisc: some View {
        ZStack {
            Circle()
                .trim(from: 0.15, to: 0.85)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 3)
                .rotationEffect(.degrees(90))

            Circle()
                .trim(from: 0.15, to: 0.15 + normalizedValue * 0.7)
                .stroke(color, lineWidth: 3)
                .rotationEffect(.degrees(90))

            Circle()
                .fill(
                    RadialGradient(
                        // Outer stop is 0.15 (not 0.08 from the global migration map) to compensate
                        // for gradient blending; keeps the knob cap visibly dimensional.
                        colors: [Color.secondary.opacity(0.2), Color.primary.opacity(0.15)],
                        center: .init(x: 0.35, y: 0.35),
                        startRadius: 0,
                        endRadius: 28
                    )
                )
                .padding(6)
        }
        .frame(width: 56, height: 56)
        .focusable(true)
        .focused($isFocused)
        .focusEffectDisabled()
        // Own focus ring: the system one hugs the 56pt disc and a bound
        // knob's 72pt halo pokes out of it. Overlay, so the layout box
        // stays 56pt.
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: Self.focusRingCornerRadius(bound: isBound))
                    .stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3)
                    .frame(width: Self.focusRingSide(bound: isBound),
                           height: Self.focusRingSide(bound: isBound))
                    .allowsHitTesting(false)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 2)
                .updating($dragLive) { _, state, _ in state = true }
                .onChanged { change in
                    if drag == nil {
                        // Option is read once, at drag start.
                        let option = NSEvent.modifierFlags.contains(.option)
                        let amountStart = option ? knobAmountDrag?.begin() : nil
                        let d = KnobDrag(startNorm: normalizedValue, option: option,
                                         amountStart: amountStart)
                        drag = d
                        // LFO edits are not in undo: no editing bracket.
                        if !d.editsAmount { onEditingChanged?(true) }
                    }
                    guard let d = drag else { return }
                    let output = d.output(translationY: change.translation.height,
                                          sensitivity: Preferences.shared.knobDragSensitivity.multiplier)
                    KnobDrag.apply(output,
                                   setValue: { value = denormalize(Self.snapped(norm: $0, detents: detents)) },
                                   setAmount: { knobAmountDrag?.change($0) })
                }
                .onEnded { _ in endDrag() }
        )
        // A cancelled drag never calls `onEnded`: close it here, so a stale
        // amount-mode drag cannot capture the next plain drag.
        .onChange(of: dragLive) { _, live in
            if !live, drag != nil { endDrag() }
        }
        .onTapGesture(count: 2) {
            guard Preferences.shared.doubleClickResetEnabled else { return }
            let mid = resetValue ?? (range.lowerBound + range.upperBound) / 2
            if detents == nil {
                value = mid
            } else {
                value = denormalize(Self.snapped(norm: ParamCurve.normalise(mid, range: range, curve: curve), detents: detents))
            }
        }
        .onKeyPress(.upArrow, phases: [.down, .repeat], action: { press in
            nudge(amount: stepFor(modifiers: press.modifiers))
            return .handled
        })
        .onKeyPress(.downArrow, phases: [.down, .repeat], action: { press in
            nudge(amount: -stepFor(modifiers: press.modifiers))
            return .handled
        })
        .onKeyPress(.rightArrow, phases: [.down, .repeat], action: { press in
            nudge(amount: stepFor(modifiers: press.modifiers))
            return .handled
        })
        .onKeyPress(.leftArrow, phases: [.down, .repeat], action: { press in
            nudge(amount: -stepFor(modifiers: press.modifiers))
            return .handled
        })
    }

    /// End the pointer drag: an amount drag tells the LFO action, a knob
    /// drag closes its editing bracket.
    private func endDrag() {
        if drag?.editsAmount == true {
            knobAmountDrag?.end()
        } else {
            onEditingChanged?(false)
        }
        drag = nil
    }

    /// Normalised position after an arrow-key nudge of `amount` (signed).
    /// With detents the nudge moves exactly one stop in its direction.
    static func nudged(norm: Double, amount: Double, detents: Int?) -> Double {
        guard let d = detents, d > 1 else { return min(1, max(0, norm + amount)) }
        let stop = 1.0 / Double(d - 1)
        let current = (norm / stop).rounded()
        let next = current + (amount > 0 ? 1 : (amount < 0 ? -1 : 0))
        return min(1, max(0, next * stop))
    }

    /// `norm` snapped to the nearest detent, or unchanged without detents.
    static func snapped(norm: Double, detents: Int?) -> Double {
        guard let d = detents, d > 1 else { return norm }
        let stop = 1.0 / Double(d - 1)
        return min(1, max(0, (norm / stop).rounded() * stop))
    }

    /// Band of the knob's reachable modulation, clamped to 0...1, or nil
    /// when nothing can move it.
    static func bandBounds(base: Double, reachDown: Double, reachUp: Double) -> (lo: Double, hi: Double)? {
        guard reachDown > 0 || reachUp > 0 else { return nil }
        return (max(0, min(1, base - reachDown)), max(0, min(1, base + reachUp)))
    }

    /// Outer halo arc shown when `modulationLookup` returns a `bound`
    /// result. Sits 8pt outside the 28pt-radius `knobDisc`. The bright
    /// arc runs from the knob's own position to the modulated value
    /// (`haloArcTrim`), with a start dot at the knob position. Opacity
    /// is 0.40 when the binding has no reach (static "this is
    /// modulated" affordance) and 0.85 when it has reach (see
    /// `haloOpacity`). Hit testing is disabled so taps pass through to the disc and to
    /// any outer modifiers (e.g. slice-D `assignableTarget`). A faint
    /// band underneath spans the reach below and above the knob
    /// (see `ModulationLookup.reach`); no band when there is no reach.
    /// Halo opacity: 0.85 when a bound LFO can move the knob (any reach),
    /// 0.40 for the bound-but-inactive look (amount 0, binding off, LFO disabled).
    /// Based on reach, not the live offset, so a unipolar LFO resting
    /// at 0 does not dim the halo each cycle.
    static func haloOpacity(_ lookup: ModulationLookup) -> Double {
        (lookup.reachDown + lookup.reachUp) > 0 ? 0.85 : 0.40
    }

    /// Quiet halo of a knob bound only to sources that cannot fire (an LFO
    /// that is off, an envelope with no trigger): a static, faint dashed
    /// ring over the knob's travel on the 72pt halo circle, no live arc,
    /// no band, no dot (0.9.1).
    private var inactiveHalo: some View {
        Circle()
            .trim(from: 0.15, to: 0.85)
            .stroke(Color.secondary.opacity(0.5),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 4]))
            .rotationEffect(.degrees(90))
            .frame(width: 72, height: 72)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func haloArc(lookup: ModulationLookup) -> some View {
        let trim = Self.haloArcTrim(base: normalizedValue, offset: lookup.offset)
        let dot = Self.haloPoint(fraction: 0.15 + max(0, min(1, normalizedValue)) * 0.7, radius: 36)
        // Dim state follows reach, not the live offset: a unipolar
        // LFO's trough contributes exactly 0 and would strobe the halo.
        let opacity = Self.haloOpacity(lookup)
        // Range band: the full swing the bound LFOs can reach
        // (reach below and above), drawn faint and thin under
        // the live arc so the user sees how far the knob is modulated.
        ZStack {
            if let b = Self.bandBounds(base: normalizedValue, reachDown: lookup.reachDown, reachUp: lookup.reachUp) {
                Circle()
                    .trim(from: 0.15 + b.lo * 0.7, to: 0.15 + b.hi * 0.7)
                    .stroke(theme.accent.opacity(0.18), lineWidth: 3)
                    .rotationEffect(.degrees(90))
                    .frame(width: 72, height: 72)
            }
            // 36pt radius -- 8pt gap from the 28pt-radius knob disc so the
            // halo doesn't read as part of the value arc. Two-layer build:
            // a wide blurred stroke for the glow, a thin sharp stroke for
            // the precise position. `.shadow(...)` produces blob artifacts
            // at the trim endpoints, so we layer + blur instead.
            Circle()
                .trim(from: trim.from, to: trim.to)
                .stroke(theme.accent.opacity(opacity * 0.5), lineWidth: 5)
                .rotationEffect(.degrees(90))
                .frame(width: 72, height: 72)
                .blur(radius: 3)
            Circle()
                .trim(from: trim.from, to: trim.to)
                .stroke(theme.accent.opacity(opacity), lineWidth: 2)
                .rotationEffect(.degrees(90))
                .frame(width: 72, height: 72)
            // Start dot: where the arc is anchored (the knob's value).
            Circle()
                .fill(theme.accent.opacity(opacity))
                .frame(width: 6, height: 6)
                .offset(x: dot.x, y: dot.y)
        }
        .allowsHitTesting(false)
    }

    var body: some View {
        VStack(spacing: 6) {
            Group {
                // Evaluated outside the TimelineView: the lookup reads the
                // observable `lfo.bindings`, so Observation re-runs this body
                // when a binding is added or removed. Unbound knobs take the
                // plain path and never redraw at display refresh.
                if let lookup = modulationLookup,
                   lookup()?.haloStyle == .inactive {
                    knobDisc.overlay { inactiveHalo }
                } else if let lookup = modulationLookup,
                   Self.needsLiveHalo(lookup()) {
                    TimelineView(.animation) { _ in
                        // Overlay, not ZStack: the 72pt halo must not grow
                        // the knob's 56pt layout box, or the disc shifts
                        // down and stops lining up with the assign-mode
                        // ring and with unbound neighbours.
                        knobDisc
                            .overlay {
                                if let m = lookup(), m.haloStyle == .live {
                                    haloArc(lookup: m)
                                }
                            }
                    }
                } else {
                    knobDisc
                }
            }
            VStack(spacing: 1) {
                // Always-on value readout above the param label. The
                // caller-supplied `displayLabel` (e.g. STUTTER's "1/4"
                // musical fraction) wins; otherwise the current value is
                // formatted with magnitude-aware decimals plus the
                // optional `unit` suffix.
                Text(resolvedValueLabel)
                    .font(.mono(.caption, weight: .semibold))
                    .foregroundStyle(valueColor ?? Color.primary)
                    .lineLimit(1)
                    .monospacedDigit()
                Text(label)
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(labelMinimumScale)
            }
        }
        .frame(width: Self.slotWidth)
        // Knobs with a halo claim extra horizontal space so the
        // 72pt-wide halo arc + soft glow don't clip against adjacent
        // dividers or sibling knobs. Plain knobs stay tight.
        .padding(.horizontal, modulationLookup != nil ? 8 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelOverride ?? label)
        .accessibilityValue(Self.accessibilityValueText(
            override: accessibilityValueOverride,
            displayLabel: accessibilityUsesDisplayLabel ? displayLabel : nil,
            normalized: normalizedValue))
        .accessibilityAdjustableAction { direction in
            let normStep = 1.0 / 20.0
            let norm = normalizedValue
            switch direction {
            case .increment: value = denormalize(Self.nudged(norm: norm, amount: normStep, detents: detents))
            case .decrement: value = denormalize(Self.nudged(norm: norm, amount: -normStep, detents: detents))
            @unknown default: break
            }
        }
        .tooltip(Self.tooltipText(label: label, help: help))
    }

    /// Text shown above the parameter label. Caller-supplied
    /// `displayLabel` wins; otherwise the current value (scaled by
    /// `valueScale`) is formatted with magnitude-aware decimals -- "1.2k"
    /// for >= 1000, integer for >= 100, one decimal for >= 10, two
    /// decimals below. The optional `unit` is appended.
    private var resolvedValueLabel: String {
        if let displayLabel { return displayLabel }
        return KnobReadout.format(value * valueScale, unit: unit)
    }

    /// Normalize value to 0-1, applying curve (inverse power)
    private var normalizedValue: Double {
        ParamCurve.normalise(value, range: range, curve: curve)
    }

    /// Convert normalized 0-1 back to value, applying curve (power)
    private func denormalize(_ norm: Double) -> Double {
        ParamCurve.denormalise(norm, range: range, curve: curve)
    }

    /// Maps a key event's modifier flags to the normalized-space step
    /// amount. `0.001` (Shift, fine) wins over `0.10` (Option, coarse)
    /// when both are held -- "fine" wins on fumble.
    private func stepFor(modifiers: EventModifiers) -> Double {
        if modifiers.contains(.shift) { return 0.001 }
        if modifiers.contains(.option) { return 0.10 }
        return 0.01
    }

    /// Nudge `normalizedValue` by `amount` (signed), clamp to `0...1`,
    /// write through `denormalize` so the curve is preserved.
    private func nudge(amount: Double) {
        value = denormalize(Self.nudged(norm: normalizedValue, amount: amount, detents: detents))
    }
}

import SwiftUI

/// Shape of the assign-mode ring: `.knob` inscribes a 56 pt knob disc,
/// `.rect` outlines the whole control (faders, pan dials).
enum AssignRing { case knob, rect }

/// View modifier marking an FX knob as a click-to-bind target during
/// assign-mode. When `engine.modAssign.assigning != nil`, the
/// wrapped view renders a green ring overlay, intercepts taps to
/// commit the binding, and turns a vertical drag into the binding's
/// amount (up is positive). When idle, the modifier is transparent --
/// existing knob drag/click behaviour is unchanged.
struct AssignableTargetModifier: ViewModifier {
    @Bindable var engine: SequencerEngine
    let target: LFOTarget
    /// False suppresses the ring and capture layer even in assign-mode
    /// (e.g. FXPanel's MASTER view, where these knobs edit the master bus).
    var enabled: Bool = true
    var ring: AssignRing = .knob

    /// Amount at the start of an assign-mode drag (0 for an unbound
    /// target); nil when no drag is in progress.
    @State private var dragStart: Double?
    /// Amount last set by the drag, shown next to the "LFO n" / "ENV n" tag;
    /// nil when not dragging or when the drag could not bind (cap).
    @State private var dragAmount: Double?
    /// True when the target had no binding from the assigning source at
    /// drag start; a tiny drag then counts as a click (default amount).
    @State private var dragWasUnbound = false
    @State private var dragMaxTravel: Double = 0
    /// The Option-drag in progress outside assign mode: the source whose
    /// amount it edits and the amount last set; nil otherwise.
    @State private var optionDrag: OptionDrag?
    private struct OptionDrag: Equatable {
        var source: ModSource
        var amount: Double
    }

    /// Option-drag on a bound knob, offered outside assign mode only (the
    /// capture layer owns drags in assign mode).
    private var amountDragAction: KnobAmountDragAction? {
        guard enabled, !engine.modAssign.isAssigning else { return nil }
        let engine = engine
        let target = target
        return KnobAmountDragAction(
            begin: {
                guard let (source, j) = ModAmountEdit.binding(for: target, in: engine) else { return nil }
                let amount = engine.bindings(of: source)[j].amount
                optionDrag = OptionDrag(source: source, amount: amount)
                return amount
            },
            change: { a in
                if ModAmountEdit.setAmount(a, target: target, in: engine) {
                    optionDrag?.amount = a
                } else {
                    // The binding vanished mid-drag: the edit ends silently.
                    optionDrag = nil
                }
            },
            end: { optionDrag = nil })
    }

    func body(content: Content) -> some View {
        let active = enabled && engine.modAssign.isAssigning
        content
            .environment(\.knobAmountDrag, amountDragAction)
            .overlay(alignment: ring == .rect ? .center : .top) {
                if active, ring == .rect {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.green, lineWidth: 2)
                        .shadow(color: Color.green.opacity(0.6), radius: 6)
                        .allowsHitTesting(false)
                        .padding(-3)
                } else if active {
                    // Match the 56pt disc geometry of `KnobView.knobDisc`
                    // so the ring inscribes the actual knob, not the
                    // surrounding VStack (knob + label).
                    Circle()
                        .stroke(Color.green, lineWidth: 2)
                        .shadow(color: Color.green.opacity(0.6), radius: 6)
                        .allowsHitTesting(false)
                        .frame(width: 56, height: 56)
                }
            }
            .overlay(alignment: .topTrailing) {
                if active, let source = engine.modAssign.assigning,
                   engine.modAssign.isBoundToAssigning(target, on: engine) {
                    ModAmountTag(source: source, amount: dragAmount)
                } else if !active, let d = optionDrag {
                    ModAmountTag(source: d.source, amount: d.amount)
                }
            }
            .overlay {
                // Capture-layer that fully absorbs taps + drags during
                // assign-mode. A `Button` consumes clicks at the AppKit
                // layer (unlike `onTapGesture`, which lets focus slip
                // through to the underlying knob -- causing both the
                // first-click-to-focus delay and a stuck focus ring).
                // `focusEffectDisabled()` keeps the capture layer from
                // drawing its own focus ring.
                if active {
                    Button {
                        engine.modAssign.commit(target: target, on: engine)
                    } label: {
                        Color.clear
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    // A drag binds the knob (on first move, from 0) or
                    // edits its existing amount, without moving the knob
                    // underneath. Release leaves assign mode, as a click does.
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { drag in
                                if dragStart == nil {
                                    let current = engine.modAssign.amount(for: target, on: engine)
                                    dragWasUnbound = current == nil
                                    dragStart = current ?? 0
                                }
                                dragMaxTravel = max(dragMaxTravel, abs(drag.translation.height))
                                let a = AssignAmountDrag.amount(
                                    start: dragStart ?? 0,
                                    translationY: drag.translation.height,
                                    sensitivity: Preferences.shared.knobDragSensitivity.multiplier)
                                if engine.modAssign.setAmount(a, target: target, on: engine) {
                                    dragAmount = a
                                }
                            }
                            .onEnded { drag in
                                if let start = dragStart {
                                    let a = AssignAmountDrag.finalAmount(
                                        start: start,
                                        translationY: drag.translation.height,
                                        wasUnbound: dragWasUnbound,
                                        maxTravel: max(dragMaxTravel, abs(drag.translation.height)),
                                        sensitivity: Preferences.shared.knobDragSensitivity.multiplier)
                                    _ = engine.modAssign.setAmount(a, target: target, on: engine)
                                }
                                dragStart = nil
                                dragWasUnbound = false
                                dragMaxTravel = 0
                                dragAmount = nil
                                engine.modAssign.finishDrag()
                            }
                    )
                }
            }
            // A drag cancelled without `onEnded` (e.g. assign mode exited
            // from elsewhere) must not leak its start into the next drag.
            .onChange(of: active) { _, isActive in
                if !isActive {
                    dragStart = nil
                    dragMaxTravel = 0
                    dragAmount = nil
                    dragWasUnbound = false
                }
                optionDrag = nil
            }
    }
}

/// The "LFO n" / "ENV n" tag at a knob's top-right, with the signed
/// amount while a drag sets it: the assign-mode tag, reused as the
/// Option-drag readout.
private struct ModAmountTag: View {
    let source: ModSource
    let amount: Double?

    var body: some View {
        HStack(spacing: 3) {
            Text(source.title)
                .foregroundStyle(.black)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.green))
            if let a = amount {
                Text(String(format: "%+.2f", a))
                    .foregroundStyle(Color.green)
                    .monospacedDigit()
            }
        }
        .font(.mono(.caption2, weight: .bold))
        .fixedSize()
        .offset(x: 6, y: -6)
        .allowsHitTesting(false)
    }
}

/// What a `KnobView` calls during an Option-drag outside assign mode.
/// Injected by `assignableTarget`; nil (the default) means the knob has
/// no LFO target and an Option-drag moves the knob.
struct KnobAmountDragAction {
    /// Drag start: the bound binding's amount, nil when no source drives the
    /// knob (the drag then moves the knob).
    let begin: @MainActor () -> Double?
    /// A new amount for the binding.
    let change: @MainActor (Double) -> Void
    /// Drag end.
    let end: @MainActor () -> Void
}

private struct KnobAmountDragKey: EnvironmentKey {
    static let defaultValue: KnobAmountDragAction? = nil
}

extension EnvironmentValues {
    var knobAmountDrag: KnobAmountDragAction? {
        get { self[KnobAmountDragKey.self] }
        set { self[KnobAmountDragKey.self] = newValue }
    }
}

extension View {
    /// Wrap an FX knob so it acts as a click-to-bind target during
    /// assign-mode (LFO or envelope). Outside assign-mode, this modifier is inert.
    func assignableTarget(_ target: LFOTarget,
                          engine: SequencerEngine,
                          enabled: Bool = true,
                          ring: AssignRing = .knob) -> some View {
        modifier(AssignableTargetModifier(engine: engine, target: target, enabled: enabled, ring: ring))
    }
}

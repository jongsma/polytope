import SwiftUI

/// Shape of the assign-mode ring: `.knob` inscribes a 56 pt knob disc,
/// `.rect` outlines the whole control (faders, pan dials).
enum AssignRing { case knob, rect }

/// View modifier marking an FX knob as a click-to-bind target during
/// assign-mode. When `engine.modAssign.assigningLFO != nil`, the
/// wrapped view renders a green ring overlay and intercepts taps to
/// commit the binding. When idle, the modifier is transparent --
/// existing knob drag/click behaviour is unchanged.
struct AssignableTargetModifier: ViewModifier {
    @Bindable var engine: SequencerEngine
    let target: LFOTarget
    /// False suppresses the ring and capture layer even in assign-mode
    /// (e.g. FXPanel's MASTER view, where these knobs edit the master bus).
    var enabled: Bool = true
    var ring: AssignRing = .knob

    func body(content: Content) -> some View {
        let active = enabled && engine.modAssign.isAssigning
        content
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
                if active, let i = engine.modAssign.assigningLFO,
                   engine.modAssign.isBoundToAssigning(target, on: engine) {
                    Text("LFO \(i + 1)")
                        .font(.mono(.caption2, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.green))
                        .offset(x: 6, y: -6)
                        .allowsHitTesting(false)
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
                }
            }
    }
}

extension View {
    /// Wrap an FX knob so it acts as a click-to-bind target during
    /// LFO assign-mode. Outside assign-mode, this modifier is inert.
    func assignableTarget(_ target: LFOTarget,
                          engine: SequencerEngine,
                          enabled: Bool = true,
                          ring: AssignRing = .knob) -> some View {
        modifier(AssignableTargetModifier(engine: engine, target: target, enabled: enabled, ring: ring))
    }
}

import SwiftUI

/// View modifier marking an FX knob as a click-to-bind target during
/// assign-mode. When `engine.modAssign.assigningLFO != nil`, the
/// wrapped view renders a green ring overlay and intercepts taps to
/// commit the binding. When idle, the modifier is transparent --
/// existing knob drag/click behaviour is unchanged.
struct AssignableTargetModifier: ViewModifier {
    @Bindable var engine: SequencerEngine
    let target: LFOTarget

    func body(content: Content) -> some View {
        let active = engine.modAssign.assigningLFO != nil
        content
            .overlay {
                if active {
                    Circle()
                        .stroke(Color.green, lineWidth: 2)
                        .shadow(color: Color.green.opacity(0.6), radius: 6)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if active {
                    engine.modAssign.commit(target: target, on: engine)
                }
            }
    }
}

extension View {
    /// Wrap an FX knob so it acts as a click-to-bind target during
    /// LFO assign-mode. Outside assign-mode, this modifier is inert.
    func assignableTarget(_ target: LFOTarget,
                          engine: SequencerEngine) -> some View {
        modifier(AssignableTargetModifier(engine: engine, target: target))
    }
}

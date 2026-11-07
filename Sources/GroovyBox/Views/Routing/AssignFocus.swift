import SwiftUI

/// True while an LFO is in assign-mode. Set at the root of the main
/// window and the mixer window; read by `.notMappable()`.
private struct AssignFocusKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var assignFocus: Bool {
        get { self[AssignFocusKey.self] }
        set { self[AssignFocusKey.self] = newValue }
    }
}

/// Dims and disables a control or region that cannot take an LFO while
/// assign-mode is active, so the green-ringed targets stand out and a
/// stray click cannot change a setting mid-assign. Inert otherwise.
private struct NotMappableModifier: ViewModifier {
    /// True: the region dims and disables itself (see `notMappable(exempt:)`).
    var exempt = false
    @Environment(\.assignFocus) private var environmentFocus
    private var assignFocus: Bool { environmentFocus && !exempt }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(assignFocus ? 0.35 : 1)
            .disabled(assignFocus)
            .animation(reduceMotion ? .none : .easeOut(duration: 0.15), value: assignFocus)
    }
}

extension View {
    /// Mark a control or region as not LFO-mappable (see `NotMappableModifier`).
    func notMappable() -> some View {
        modifier(NotMappableModifier())
    }

    /// `notMappable()`, off while `exempt`: the step grid during envelope
    /// assign mode, which dims all but the envelope's trigger cells itself
    /// (0.9.1 addendum 3).
    func notMappable(exempt: Bool) -> some View {
        modifier(NotMappableModifier(exempt: exempt))
    }
}

extension View {
    /// Focus-independent Esc: while assigning, a zero-size button carrying
    /// `.cancelAction` cancels assign-mode. `.onKeyPress` needs a focused
    /// view, which `.notMappable()` can disable; key equivalents do not.
    func cancelsAssignOnEscape(_ engine: SequencerEngine) -> some View {
        background {
            if engine.modAssign.isAssigning {
                Button("Cancel assign mode") { engine.modAssign.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }
}

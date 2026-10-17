import SwiftUI

/// Hover text (and accessibility labels) for the pattern housekeeping
/// cluster and both `RollButtons`. Kept here so the strings are tested.
enum PatternToolbarText {
    static func undo(name: String?) -> String {
        guard let name else { return "Nothing to undo" }
        return "Undo \(name) (Cmd+Z)"
    }

    static func redo(name: String?) -> String {
        guard let name else { return "Nothing to redo" }
        return "Redo \(name) (Shift+Cmd+Z)"
    }

    static let copy = "Copy track: pattern and sound (Cmd+C)"

    static func paste(canPaste: Bool) -> String {
        canPaste
            ? "Paste track: replace this track's pattern and sound (Cmd+V)"
            : "Paste track: copy a track first"
    }

    static let clear = "Clear pattern: empty this track, keep its sound (Cmd+Delete)"

    /// `subject` is "pattern" or "sound".
    static func mutate(_ subject: String) -> String {
        "Mutate \(subject): small random changes to this track's \(subject)"
    }

    static func randomise(_ subject: String) -> String {
        subject == "pattern"
            ? "Randomise pattern: a new random pattern in this rhythm mode"
            : "Randomise \(subject): new random values for this track's \(subject)"
    }

    static func back(_ subject: String) -> String {
        "Back to the \(subject) before the last mutate or randomise"
    }
}

/// The pattern housekeeping cluster after the RHYTHM menu:
/// `[undo redo] [mutate randomise back] [copy paste clear]`.
/// One view so the groups cannot drift apart.
struct PatternToolbar: View {
    @Bindable var engine: SequencerEngine
    let track: String

    var body: some View {
        let history = engine.patternHistory
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ToolbarIconButton(symbol: "arrow.uturn.backward",
                                  text: PatternToolbarText.undo(name: history.undoName),
                                  enabled: history.canUndo) { engine.undo() }
                ToolbarIconButton(symbol: "arrow.uturn.forward",
                                  text: PatternToolbarText.redo(name: history.redoName),
                                  enabled: history.canRedo) { engine.redo() }
            }
            RollButtons(
                subject: "pattern",
                canStepBack: engine.rollHistory.canPopPattern(track: track),
                rollDisabled: false,
                onMutate: { engine.rollPattern(track: track, kind: .mutate) },
                onRandomise: { engine.rollPattern(track: track, kind: .randomise) },
                onBack: { engine.stepBackPattern(track: track) })
            HStack(spacing: 4) {
                ToolbarIconButton(symbol: "doc.on.doc",
                                  text: PatternToolbarText.copy) { engine.copyTrack(track) }
                ToolbarIconButton(symbol: "doc.on.clipboard",
                                  text: PatternToolbarText.paste(canPaste: engine.canPaste),
                                  enabled: engine.canPaste) { engine.pasteTrack(track) }
                ToolbarIconButton(symbol: "eraser",
                                  text: PatternToolbarText.clear) { engine.clearPattern(track) }
            }
        }
    }
}

/// Icon-only action button in the editor's rhythm row (`.bordered`,
/// `.small`). The tooltip sits outside `.disabled` so a disabled button
/// still says why.
struct ToolbarIconButton: View {
    let symbol: String
    let text: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel(text)
        .disabled(!enabled)
        .tooltip(text)
    }
}

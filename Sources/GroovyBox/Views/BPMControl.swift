import SwiftUI

/// The BPM field's edit state: whether the field is open and what has been
/// typed. One flag drives one field, so it can never show twice, and
/// `commit()` / `cancel()` do nothing once it is closed, so the focus loss
/// that follows Return or Escape cannot commit again (0.9.2).
struct BPMEdit: Equatable {
    static let range: ClosedRange<Double> = 40...300
    /// Every legal tempo has at most three digits.
    static let maxDigits = 3

    private(set) var isEditing = false
    private(set) var text = ""
    /// The text the field opened with; committing it unchanged keeps the
    /// tempo, so a fractional tempo is not snapped to its display.
    private var openedText = ""

    static func clamp(_ bpm: Double) -> Double {
        min(max(bpm, range.lowerBound), range.upperBound)
    }

    /// Drag-to-adjust: up raises the tempo a third of a BPM per point.
    static func dragged(from start: Double, translationHeight: CGFloat) -> Double {
        clamp(start - Double(translationHeight) / 3)
    }

    /// Open the field on the current tempo (the field selects it all on
    /// focus). Already open: keep what has been typed.
    mutating func begin(bpm: Double) {
        guard !isEditing else { return }
        isEditing = true
        text = "\(Int(bpm))"
        openedText = text
    }

    /// The field's text changed: keep digits only, at most three.
    mutating func type(_ newText: String) {
        guard isEditing else { return }
        text = String(newText.filter { ("0"..."9").contains($0) }.prefix(Self.maxDigits))
    }

    /// Return, Tab or focus loss: close the field. Returns the clamped new
    /// tempo, or nil when closed already, unchanged, empty or not a number.
    mutating func commit() -> Double? {
        guard isEditing else { return nil }
        isEditing = false
        let typed = text
        text = ""
        guard typed != openedText, let value = Double(typed) else { return nil }
        return Self.clamp(value)
    }

    /// Escape: close the field without changing the tempo.
    mutating func cancel() {
        isEditing = false
        text = ""
    }
}

struct BPMControl: View {
    /// `.standalone`: its own glass pill. `.display`: plain text sized for a
    /// row of the control bar's display (`ControlBarDisplay`). The edit
    /// model, focus handling, fixed number width and drag are the same.
    enum Style {
        case standalone, display

        /// The number and the field share this width, so opening the field
        /// does not resize the item (a relayout under the glass background,
        /// or a shift of the centred display row).
        var numberWidth: CGFloat { self == .standalone ? 48 : 34 }
        var labelFont: Font { self == .standalone ? .mono(.headline) : .mono(.caption) }
        var numberFont: Font {
            self == .standalone ? .mono(.title3, weight: .semibold) : .mono(.body, weight: .semibold)
        }
    }

    @Binding var bpm: Double
    var style: Style = .standalone
    @State private var edit: BPMEdit
    @State private var dragStartBPM: Double?
    @FocusState private var fieldFocused: Bool

    @Environment(\.theme) private var theme

    /// `edit` seeds the edit state; tests pass an open one to measure the
    /// field.
    init(bpm: Binding<Double>, style: Style = .standalone, edit: BPMEdit = BPMEdit()) {
        _bpm = bpm
        self.style = style
        _edit = State(initialValue: edit)
    }

    var body: some View {
        HStack(spacing: style == .standalone ? 8 : 5) {
            Text("BPM")
                .font(style.labelFont)
                .foregroundStyle(.secondary)

            number
                .frame(width: style.numberWidth, alignment: .trailing)
        }
        .modifier(BPMChrome(style: style))
        // Tab and clicking away move focus off the field: confirm.
        .onChange(of: fieldFocused) { _, focused in
            if !focused { commit() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tempo")
        .accessibilityValue("\(Int(bpm)) BPM")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: bpm = min(BPMEdit.range.upperBound, bpm + 1)
            case .decrement: bpm = max(BPMEdit.range.lowerBound, bpm - 1)
            @unknown default: break
            }
        }
        .tooltip("Tempo (BPM) -- drag to adjust, click to type")
    }

    @ViewBuilder
    private var number: some View {
        if edit.isEditing {
            TextField("", text: Binding(get: { edit.text }, set: { edit.type($0) }))
                .font(style.numberFont)
                .foregroundStyle(theme.hihat)
                .multilineTextAlignment(.trailing)
                .modifier(BPMFieldChrome(style: style))
                .focused($fieldFocused)
                .onSubmit { commit() }
                .onExitCommand { edit.cancel() }
                // .handled keeps ContentView's window-level Escape cascade
                // (close the editor, let held steps go) from also running.
                .onKeyPress(.escape) {
                    edit.cancel()
                    return .handled
                }
                // Focusing an NSTextField selects all its text.
                .onAppear { fieldFocused = true }
                .task {
                    // A field that never got focus would never lose it
                    // either: close it rather than leave it open.
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled && !fieldFocused { commit() }
                }
        } else {
            Text("\(Int(bpm))")
                .font(style.numberFont)
                .foregroundStyle(theme.hihat)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture { edit.begin(bpm: bpm) }
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { drag in
                            let start = dragStartBPM ?? bpm
                            dragStartBPM = start
                            bpm = BPMEdit.dragged(from: start,
                                                  translationHeight: drag.translation.height)
                        }
                        .onEnded { _ in dragStartBPM = nil }
                )
        }
    }

    private func commit() {
        if let value = edit.commit() { bpm = value }
    }
}

/// The standalone BPM pill's glass; the display style has none (the
/// display's panel is its background).
private struct BPMChrome: ViewModifier {
    let style: BPMControl.Style

    func body(content: Content) -> some View {
        switch style {
        case .standalone:
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .liquidGlassBackground()
                .clipShape(RoundedRectangle(cornerRadius: 8))
        case .display:
            content
        }
    }
}

/// In the display a bordered field would be taller than the display's
/// 18 pt row; a plain field on a light fill keeps the row height.
private struct BPMFieldChrome: ViewModifier {
    let style: BPMControl.Style

    func body(content: Content) -> some View {
        switch style {
        case .standalone:
            content
        case .display:
            content
                .textFieldStyle(.plain)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.12)))
        }
    }
}

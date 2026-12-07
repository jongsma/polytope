import SwiftUI

/// The toolbar's export status, right after the Export button: a small
/// progress bar, the label and Cancel while an export renders or writes,
/// then "Exported to <folder>" with Reveal in Finder. `TransportToolbar`
/// shows it only while the controller is not idle, so the idle toolbar is
/// unchanged.
///
/// Compact (narrow windows, `ControlBarMode.showsCompactStatus`): a small
/// progress ring, or a checkmark when finished; a click shows the full
/// item in a popover.
struct ExportStatusItem: View {
    let controller: ExportController
    var compact: Bool = false

    @State private var showsDetails = false

    var body: some View {
        if compact {
            compactBody
        } else {
            full
        }
    }

    @ViewBuilder private var full: some View {
        switch controller.phase {
        case .idle:
            EmptyView()
        case .rendering, .writing:
            progress
        case .finished:
            finished
        }
    }

    /// The compact form's symbol: nil while rendering or writing (the
    /// progress ring shows instead) and when idle.
    static func compactSymbol(_ phase: ExportController.Phase) -> String? {
        if case .finished = phase { return "checkmark.circle" }
        return nil
    }

    @ViewBuilder private var compactBody: some View {
        if controller.phase != .idle {
            Button { showsDetails.toggle() } label: {
                if let symbol = Self.compactSymbol(controller.phase) {
                    Image(systemName: symbol)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView(value: controller.fraction)
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .frame(width: 16, height: 16)
                }
            }
            .buttonStyle(.borderless)
            .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                full.padding(10)
            }
            .accessibilityLabel(compactAccessibilityLabel)
            .accessibilityHint("Shows details")
            .tooltip(controller.label)
        }
    }

    private var compactAccessibilityLabel: String {
        controller.isBusy
            ? Self.accessibilityLabel(label: controller.label, fraction: controller.fraction)
            : controller.label
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ProgressView(value: controller.fraction)
                .progressViewStyle(.linear)
                .frame(width: 90)
            Text(controller.label)
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            Button { controller.cancel() } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(!Self.canCancel(controller.phase))
            .accessibilityLabel("Cancel export")
            // Outside `.disabled`, so it still explains a greyed-out Cancel.
            .tooltip(Self.cancelHelp(controller.phase))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.accessibilityLabel(label: controller.label,
                                                    fraction: controller.fraction))
    }

    private var finished: some View {
        HStack(spacing: 6) {
            Text(controller.label)
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                // Bounded: a long folder name must not widen the bar.
                .truncationMode(.middle)
                .frame(maxWidth: 220)
                .fixedSize(horizontal: false, vertical: true)
                // The full text when the middle is cut.
                .tooltip(controller.label)
                .contentShape(Rectangle())
                .onTapGesture { controller.dismissFinished() }
                // A tap gesture is no VoiceOver action: name the dismiss.
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "Dismiss") { controller.dismissFinished() }
            Button("Reveal in Finder") { controller.revealInFinder() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(controller.label)
    }

    /// Only a render can be cancelled; the write always completes.
    static func canCancel(_ phase: ExportController.Phase) -> Bool {
        phase == .rendering
    }

    static func cancelHelp(_ phase: ExportController.Phase) -> String {
        canCancel(phase) ? "Cancel export" : "Writing cannot be cancelled"
    }

    /// The label and the percentage, e.g. "Exporting mix..., 42 percent".
    static func accessibilityLabel(label: String, fraction: Double) -> String {
        let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
        return "\(label), \(percent) percent"
    }
}

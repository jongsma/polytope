import SwiftUI

/// The toolbar's export status, right after the Export button: a small
/// progress bar, the label and Cancel while an export renders or writes,
/// then "Exported to <folder>" with Reveal in Finder. `TransportToolbar`
/// shows it only while the controller is not idle, so the idle toolbar is
/// unchanged.
struct ExportStatusItem: View {
    let controller: ExportController

    var body: some View {
        switch controller.phase {
        case .idle:
            EmptyView()
        case .rendering, .writing:
            progress
        case .finished:
            finished
        }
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
                .fixedSize()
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

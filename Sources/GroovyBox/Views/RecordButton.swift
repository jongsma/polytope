import AppKit
import SwiftUI

/// The toolbar's Record button, directly left of Play: `record.circle`
/// idle; while recording `record.circle.fill` and the elapsed time, red.
/// No keyboard shortcut here: Cmd+R lives on the File menu item, which
/// is disabled while a text field is edited.
struct RecordButton: View {
    let recorder: LiveRecorder
    /// Disabled until the engine is ready, like Play.
    let isReady: Bool
    /// False while Play is off (an empty song in SONG mode): no new take,
    /// but a running one can still be ended.
    var canPlay: Bool = true

    @Environment(\.theme) private var theme

    /// The elapsed text's fixed width: "0:00:00" in the mono body font.
    static let elapsedWidth: CGFloat = {
        let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        return ceil(("0:00:00" as NSString).size(withAttributes: [.font: font]).width) + 2
    }()

    static func accessibilityLabel(isRecording: Bool, elapsed: Double) -> String {
        isRecording ? "Stop recording, " + LiveRecorder.elapsedText(elapsed) : "Record"
    }

    var body: some View {
        Button { recorder.toggleRecord() } label: {
            if recorder.isRecording {
                // The elapsed time is not observed: redraw it four times a second.
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    HStack(spacing: 4) {
                        Image(systemName: "record.circle.fill")
                        Text(LiveRecorder.elapsedText(recorder.elapsedSeconds))
                            .font(.mono(.body))
                            .monospacedDigit()
                            // Wide enough for "0:00:00": a starting take or
                            // the first hour never widens the bar.
                            .frame(width: Self.elapsedWidth, alignment: .leading)
                    }
                    .foregroundStyle(theme.destructive)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.accessibilityLabel(isRecording: true,
                                                                elapsed: recorder.elapsedSeconds))
                }
            } else {
                Image(systemName: "record.circle")
                    .accessibilityLabel(Self.accessibilityLabel(isRecording: false, elapsed: 0))
            }
        }
        .tint(recorder.isRecording ? theme.destructive : nil)
        .disabled(!isReady || (!canPlay && !recorder.isRecording))
        .tooltip(recorder.isRecording ? "Stop recording (⌘R)" : "Record the master output (⌘R)")
    }
}

/// The saved-take notice left of Record, shown only while the recorder's
/// phase is `.notice`: the message (a click dismisses it) and Show in
/// Finder when there is a file. Compact (narrow windows): a checkmark,
/// or a warning when no file was saved; a click shows the notice in a
/// popover.
struct RecordingStatusItem: View {
    let recorder: LiveRecorder
    var compact: Bool = false

    @State private var showsDetails = false

    /// The compact form's symbol: a checkmark for a saved take, a warning
    /// for a notice without a file.
    static func compactSymbol(_ notice: LiveRecorder.TakeNotice) -> String {
        notice.fileURL != nil ? "checkmark.circle" : "exclamationmark.triangle"
    }

    var body: some View {
        if case .notice(let notice) = recorder.phase {
            if compact {
                Button { showsDetails.toggle() } label: {
                    Image(systemName: Self.compactSymbol(notice))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                    full(notice).padding(10)
                }
                .accessibilityLabel(notice.message)
                .accessibilityHint("Shows details")
                .tooltip(notice.message)
            } else {
                full(notice)
            }
        }
    }

    private func full(_ notice: LiveRecorder.TakeNotice) -> some View {
            HStack(spacing: 6) {
                Text(notice.message)
                    .font(.mono(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 260)
                    .contentShape(Rectangle())
                    .onTapGesture { recorder.dismissNotice() }
                    // A tap gesture is no VoiceOver action: name the dismiss.
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "Dismiss") { recorder.dismissNotice() }
                    .tooltip(notice.message + " (click to dismiss)")
                if notice.fileURL != nil {
                    Button("Show in Finder") { recorder.revealInFinder() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tooltip("Show the take in the Finder")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(notice.message)
    }
}

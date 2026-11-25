import AppKit
import SwiftUI

/// Polytope > About Polytope: the app icon and name, version and build
/// (with "Beta" below 1.0), the release date, the copyright, where Polytope
/// came from with an Acknowledgements button (the bundled `NOTICE`), links
/// to the manual and What's New, and for beta builds where to send
/// feedback. Replaces the standard About panel (`HelpCommands`).
struct AboutWindow: View {
    static let sceneID = "about"
    static let title = "About Polytope"

    let info: AboutInfo
    @Environment(\.openWindow) private var openWindow
    @State private var showsAcknowledgements = false

    /// "Version 0.9.2 (8) Beta".
    static func versionText(_ info: AboutInfo) -> String? {
        info.versionLine.map { info.isBeta ? "\($0) Beta" : $0 }
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("Polytope")
                .font(.mono(.title2, weight: .semibold))
            if let version = Self.versionText(info) {
                Text(version)
                    .font(.mono(.callout))
                    .textSelection(.enabled)
            }
            if let date = info.releaseDate {
                Text("Released \(date)")
                    .font(.mono(.callout))
                    .foregroundStyle(.secondary)
            }
            Text(info.copyright)
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                Text(AboutInfo.originLine)
                    .font(.mono(.caption))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Acknowledgements") { showsAcknowledgements = true }
                    .controlSize(.small)
            }
            .padding(.top, 4)
            HStack(spacing: 12) {
                Button("Manual") { openWindow(id: ManualWindow.sceneID) }
                Button("What's New") {
                    WhatsNewPresenter.shared.showFromHelp()
                    openWindow(id: WhatsNewWindow.sceneID)
                }
            }
            .padding(.top, 4)
            if info.isBeta {
                Text(AboutInfo.feedbackLine)
                    .font(.mono(.caption))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 380)
        .sheet(isPresented: $showsAcknowledgements) {
            AcknowledgementsSheet()
        }
    }
}

/// The bundled `NOTICE`, scrollable and selectable.
private struct AcknowledgementsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(Acknowledgements.noticeText() ?? "")
                    .font(.mono(.caption))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 420)
    }
}

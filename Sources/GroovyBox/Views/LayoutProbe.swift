import SwiftUI

/// Test-only: where the main window's views landed, and the mixer
/// column's selection closures, for the hosted main-window tests
/// (`MainWindowRig`). The app never sets a probe, so `probeFrame` adds
/// nothing that runs there.
///
/// Must stay unobserved: never make this `@Observable`. A write from
/// `onGeometryChange` would then re-run the bodies that report it.
@MainActor
final class LayoutProbe {
    /// Frames in the window's global (top-left origin) space, by key.
    var frames: [String: CGRect] = [:]
    /// Whether each probed view is enabled (`isEnabled` where it sits), by key.
    var enabled: [String: Bool] = [:]
    /// The mixer column's `onTouch` / `onOpen` closures, by track, so a
    /// test can call the real ContentView closures directly.
    var mixerCallbacks: [String: (touch: () -> Void, open: () -> Void)] = [:]

    static func row(_ track: String) -> String { "row.\(track)" }
    static func cells(_ track: String) -> String { "cells.\(track)" }
    static func namePill(_ track: String) -> String { "namePill.\(track)" }
    static func mixer(_ track: String) -> String { "mixer.\(track)" }
    static func meter(_ track: String) -> String { "meter.\(track)" }
    static func fader(_ track: String) -> String { "fader.\(track)" }
    static func pan(_ track: String) -> String { "pan.\(track)" }
    static func beatMarker(_ column: Int) -> String { "beatMarker.\(column)" }
    static let songPanel = "songPanel"
}

extension EnvironmentValues {
    /// Set only by the hosted main-window tests.
    @Entry var layoutProbe: LayoutProbe? = nil
}

extension View {
    /// Reports this view's global frame to the layout probe under `key`;
    /// without a probe (the app) it adds nothing that runs.
    func probeFrame(_ key: String) -> some View {
        modifier(ProbeFrame(key: key))
    }
}

private struct ProbeFrame: ViewModifier {
    let key: String
    @Environment(\.layoutProbe) private var probe
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if let probe {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                probe.frames[key] = frame
            }
            .onChange(of: isEnabled, initial: true) { _, on in
                probe.enabled[key] = on
            }
        } else {
            content
        }
    }
}

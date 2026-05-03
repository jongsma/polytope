import SwiftUI

/// Settings panel rendered inside the standard SwiftUI `Settings { }`
/// scene -- bound to `Cmd+,` automatically. Tabbed layout matches macOS
/// conventions (System Settings, Mac App Store, Numbers, etc.).
struct PreferencesView: View {
    @Bindable var preferences: Preferences

    var body: some View {
        TabView {
            GeneralPreferences(preferences: preferences)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(0)

            EditorPreferences(preferences: preferences)
                .tabItem { Label("Editor", systemImage: "slider.horizontal.3") }
                .tag(1)

            AccessibilityPreferences(preferences: preferences)
                .tabItem { Label("Accessibility", systemImage: "accessibility") }
                .tag(2)
        }
        .frame(width: 480, height: 320)
    }
}

private struct GeneralPreferences: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Picker("Theme", selection: $preferences.themeRawValue) {
                ForEach(ThemeVariant.allCases) { variant in
                    Text(variant.displayName).tag(variant.rawValue)
                }
            }
            .pickerStyle(.menu)

            Text(themeBlurb)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
    }

    private var themeBlurb: String {
        "System follows the OS appearance. Catppuccin variants override accent colour and per-track lane colours; chrome (window backgrounds, materials) stays semantic."
    }
}

private struct EditorPreferences: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Toggle("Hide mini step lane",
                   isOn: $preferences.hideMiniStepLane)
            Text(stepLaneBlurb)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
    }

    private var stepLaneBlurb: String {
        "Hides the editor's mini step lane for Manual mode (where the main grid above is already the editing surface). Phase and Polyrhythm always show the lane regardless -- their source / shifted / result rows have no other home in the UI."
    }
}

private struct AccessibilityPreferences: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section {
                Slider(
                    value: $preferences.peakHoldSeconds,
                    in: 0.5...5.0,
                    step: 0.1
                ) {
                    Text("Peak-hold duration")
                } minimumValueLabel: {
                    Text("0.5")
                        .font(.caption)
                        .monospacedDigit()
                } maximumValueLabel: {
                    Text("5.0")
                        .font(.caption)
                        .monospacedDigit()
                }
                Text(String(format: "%.1f s", preferences.peakHoldSeconds))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } header: {
                Text("Mixer meters")
            } footer: {
                Text("How long the peak-hold marker on each meter stays at the captured peak before releasing.")
            }

            Section {
                Toggle("Honour macOS Reduce Motion",
                       isOn: $preferences.respectReduceMotion)
                Text("When enabled (default), animations are suppressed when macOS's Reduce Motion accessibility setting is on. Disable to keep animations regardless of the OS setting.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Motion")
            }

            Section {
                Toggle("Show tooltips", isOn: $preferences.tooltipsEnabled)
                    .help("Show hover tooltips on interactive controls. When off, .tooltip(...) calls are no-ops.")
            } header: {
                Text("Tooltips")
            }
        }
        .formStyle(.grouped)
    }
}

#Preview {
    PreferencesView(preferences: Preferences.shared)
}

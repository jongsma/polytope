import Foundation
import SwiftUI

/// App-wide preferences. Centralised wrapper around UserDefaults under the
/// `com.tonefreak.groovybox.preferences.*` namespace. Views bind to these
/// directly (via `@Bindable`); each property write-through persists to
/// UserDefaults.
///
/// Covers theme + accent override, mini step-lane visibility, mixer
/// peak-hold duration, Reduce Motion / tooltip toggles, startup
/// behaviour, session defaults (BPM, groove, step count, master
/// volume), per-track defaults (engine map, gain, pan spread, timbre
/// drift), the safety-clip ceiling, export defaults (format, mode,
/// bypass FX, tail, folder), and accessibility extras (knob drag
/// sensitivity, double-click reset).
@Observable
@MainActor
final class Preferences {
    static let shared = Preferences(defaults: .standard)

    private static let prefix = "com.tonefreak.groovybox.preferences."
    static let themeKey = prefix + "theme"
    static let peakHoldKey = prefix + "peakHoldSeconds"
    static let hideStepLaneKey = prefix + "hideMiniStepLane"
    static let respectReduceMotionKey = prefix + "respectReduceMotion"
    static let tooltipsEnabledKey = prefix + "tooltipsEnabled"

    static let showsMixerColumnKey = prefix + "showsMixerColumn"

    static let startupModeKey = prefix + "startupMode"
    static let defaultPresetBookmarkKey = prefix + "defaultPresetBookmark"
    static let accentOverrideKey = prefix + "accentOverride"

    static let defaultBPMKey = prefix + "defaultBPM"
    static let defaultGrooveStyleKey = prefix + "defaultGrooveStyle"
    static let defaultStepCountKey = prefix + "defaultStepCount"
    static let defaultMasterVolumeKey = prefix + "defaultMasterVolume"

    static let defaultEngineByTrackKey = prefix + "defaultEngineByTrack"
    static let defaultTrackGainKey = prefix + "defaultTrackGain"
    static let defaultPanSpreadKey = prefix + "defaultPanSpread"
    static let defaultTimbreDriftKey = prefix + "defaultTimbreDrift"

    static let safetyClipCeilingKey = prefix + "safetyClipCeiling"

    static let defaultExportFormatKey = prefix + "defaultExportFormat"
    static let defaultExportModeKey = prefix + "defaultExportMode"
    static let defaultBypassFXKey = prefix + "defaultBypassFX"
    static let defaultExportTailKey = prefix + "defaultExportTail"
    static let defaultExportFolderBookmarkKey = prefix + "defaultExportFolderBookmark"
    static let knobDragSensitivityKey = prefix + "knobDragSensitivity"
    static let doubleClickResetEnabledKey = prefix + "doubleClickResetEnabled"
    static let chokeSameStepKey = prefix + "chokeSameStep"
    static let patternPadClickKey = prefix + "patternPadClick"
    static let trackPasteKey = prefix + "trackPaste"
    static let lastPresetArtistKey = prefix + "lastPresetArtist"

    static let recordingFolderBookmarkKey = prefix + "recordingFolderBookmark"
    static let recordingNamePrefixKey = prefix + "recordingNamePrefix"
    static let recordingDateFormatKey = prefix + "recordingDateFormat"
    static let recordingIncludesPresetNameKey = prefix + "recordingIncludesPresetName"
    static let recordingFormatKey = prefix + "recordingFormat"

    private let defaults: UserDefaults

    /// Selected theme variant raw value. Defaults to `.system`.
    var themeRawValue: String {
        didSet { defaults.set(themeRawValue, forKey: Self.themeKey) }
    }

    /// Mixer peak-hold duration in seconds. Range 0.5...5.0; live-read by
    /// `MeterUiState`.
    var peakHoldSeconds: Double {
        didSet { defaults.set(peakHoldSeconds, forKey: Self.peakHoldKey) }
    }

    /// When true, the editor's mini step lane is hidden even for rhythm
    /// modes that normally show it (manual / phase / polyrhythm). Default
    /// false -- the lane stays visible for those modes. Algorithmic modes
    /// always hide the lane regardless of this setting.
    var hideMiniStepLane: Bool {
        didSet { defaults.set(hideMiniStepLane, forKey: Self.hideStepLaneKey) }
    }

    /// When true (default), the app honours macOS's Reduce Motion setting
    /// and suppresses non-essential animation. When false, animations
    /// always run regardless of the OS setting.
    var respectReduceMotion: Bool {
        didSet { defaults.set(respectReduceMotion, forKey: Self.respectReduceMotionKey) }
    }

    /// When true (default), interactive controls show tooltips on
    /// hover via the `.tooltip(_:)` view modifier. When false, all
    /// `.tooltip(...)` calls are no-ops.
    var tooltipsEnabled: Bool {
        didSet { defaults.set(tooltipsEnabled, forKey: Self.tooltipsEnabledKey) }
    }

    /// When true (default), the main window shows the mixer column.
    var showsMixerColumn: Bool {
        didSet { defaults.set(showsMixerColumn, forKey: Self.showsMixerColumnKey) }
    }

    /// Startup behaviour: which pattern/preset to load on launch.
    var startupMode: StartupMode {
        didSet { defaults.set(startupMode.rawValue, forKey: Self.startupModeKey) }
    }

    /// Security-scoped bookmark for the user-picked default preset file.
    /// Only consulted when `startupMode == .defaultPreset`.
    var defaultPresetBookmark: Data? {
        didSet { defaults.set(defaultPresetBookmark, forKey: Self.defaultPresetBookmarkKey) }
    }

    /// Accent colour override. `.theme` means follow the active theme;
    /// `.palette(hex:)` pins a specific colour.
    var accentOverride: AccentOverride {
        didSet {
            if let data = try? JSONEncoder().encode(accentOverride) {
                defaults.set(data, forKey: Self.accentOverrideKey)
            }
        }
    }

    /// Default BPM for new sessions. Factory default: 120.
    var defaultBPM: Double {
        didSet { defaults.set(defaultBPM, forKey: Self.defaultBPMKey) }
    }

    /// Default groove style label for new sessions. Factory default: "Swing 65%".
    var defaultGrooveStyle: String {
        didSet { defaults.set(defaultGrooveStyle, forKey: Self.defaultGrooveStyleKey) }
    }

    /// "Default track length": the length of new and cleared tracks, never
    /// applied to the open session's tracks. Factory default: 16. Kept
    /// under the old `defaultStepCount` key.
    var defaultStepCount: Int {
        didSet { defaults.set(defaultStepCount, forKey: Self.defaultStepCountKey) }
    }

    /// The lengths the "Default track length" picker offers.
    static let defaultTrackLengthOptions = [16, 32, 64]

    /// Default master volume (0...1). Factory default: 0.8.
    var defaultMasterVolume: Float {
        didSet { defaults.set(defaultMasterVolume, forKey: Self.defaultMasterVolumeKey) }
    }

    /// Default synth engine assignment keyed by track name. Empty means
    /// use the built-in engine defaults.
    var defaultEngineByTrack: [String: String] {
        didSet {
            if let data = try? JSONEncoder().encode(defaultEngineByTrack) {
                defaults.set(data, forKey: Self.defaultEngineByTrackKey)
            }
        }
    }

    /// Default per-track gain (linear, 0...1.5). Factory default: 1.0.
    var defaultTrackGain: Float {
        didSet { defaults.set(defaultTrackGain, forKey: Self.defaultTrackGainKey) }
    }

    /// Default stereo pan spread (0...1). Factory default: 0.6.
    var defaultPanSpread: Float {
        didSet { defaults.set(defaultPanSpread, forKey: Self.defaultPanSpreadKey) }
    }

    /// Default timbre drift amount (0...1). Factory default: 0.15.
    var defaultTimbreDrift: Float {
        didSet { defaults.set(defaultTimbreDrift, forKey: Self.defaultTimbreDriftKey) }
    }

    /// Safety clip ceiling in dBFS (negative). Factory default: -0.3.
    var safetyClipCeiling: Float {
        didSet { defaults.set(safetyClipCeiling, forKey: Self.safetyClipCeilingKey) }
    }

    var defaultExportFormat: String {
        didSet { defaults.set(defaultExportFormat, forKey: Self.defaultExportFormatKey) }
    }

    var defaultExportMode: String {
        didSet { defaults.set(defaultExportMode, forKey: Self.defaultExportModeKey) }
    }

    var defaultBypassFX: Bool {
        didSet { defaults.set(defaultBypassFX, forKey: Self.defaultBypassFXKey) }
    }

    /// The export window's TAIL choice, remembered like BYPASS FX. Factory
    /// default: LOOP.
    var defaultExportTail: ExportTail {
        didSet { defaults.set(defaultExportTail.rawValue, forKey: Self.defaultExportTailKey) }
    }

    /// Security-scoped bookmark for the user-picked default export
    /// folder. Only consulted when the user opens the export sheet --
    /// sets the panel's starting directory.
    var defaultExportFolderBookmark: Data? {
        didSet { defaults.set(defaultExportFolderBookmark, forKey: Self.defaultExportFolderBookmarkKey) }
    }

    var knobDragSensitivity: KnobDragSensitivity {
        didSet { defaults.set(knobDragSensitivity.rawValue, forKey: Self.knobDragSensitivityKey) }
    }

    var doubleClickResetEnabled: Bool {
        didSet { defaults.set(doubleClickResetEnabled, forKey: Self.doubleClickResetEnabledKey) }
    }

    /// Choke groups: what happens when two sounds in one group hit on the
    /// same step. App-wide, not saved in presets; pushed into the pattern
    /// by `SequencerEngine.applyPreferences` and `ContentView`. Factory
    /// default: both play.
    var chokeSameStep: ChokeSameStep {
        didSet { defaults.set(chokeSameStep.rawValue, forKey: Self.chokeSameStepKey) }
    }

    /// "Pattern pad click": what a plain click on a pattern pad does while
    /// playing. App-wide, not saved in presets; read live by
    /// `SequencerEngine.padClickMode` (wired in `applyPreferences`).
    /// Factory default: select and queue.
    var patternPadClick: PatternPadClick {
        didSet { defaults.set(patternPadClick.rawValue, forKey: Self.patternPadClickKey) }
    }

    /// "Track paste": whether Cmd+V on a track pastes its sound into the
    /// kit as well as its rhythm. App-wide, not saved in presets; read live
    /// by `SequencerEngine.trackPasteMode`. Factory default: rhythm and
    /// sound.
    var trackPaste: TrackPasteMode {
        didSet { defaults.set(trackPaste.rawValue, forKey: Self.trackPasteKey) }
    }

    /// Artist last typed in the Save as Preset sheet, prefilled next time
    /// when the open pattern has no artist. Empty when none.
    var lastPresetArtist: String {
        didSet { defaults.set(lastPresetArtist, forKey: Self.lastPresetArtistKey) }
    }

    // MARK: Recording (live takes)

    /// Security-scoped bookmark of the chosen Recordings folder; nil means
    /// the default `~/Music/Polytope/Recordings`.
    var recordingFolderBookmark: Data? {
        didSet { defaults.set(recordingFolderBookmark, forKey: Self.recordingFolderBookmarkKey) }
    }

    /// First part of a take's name. Default "Polytope"; may be empty.
    var recordingNamePrefix: String {
        didSet { defaults.set(recordingNamePrefix, forKey: Self.recordingNamePrefixKey) }
    }

    var recordingDateFormat: RecordingDateFormat {
        didSet { defaults.set(recordingDateFormat.rawValue, forKey: Self.recordingDateFormatKey) }
    }

    /// Put the loaded preset's name in a take's name. Default on.
    var recordingIncludesPresetName: Bool {
        didSet { defaults.set(recordingIncludesPresetName, forKey: Self.recordingIncludesPresetNameKey) }
    }

    var recordingFormat: RecordingFileFormat {
        didSet { defaults.set(recordingFormat.rawValue, forKey: Self.recordingFormatKey) }
    }

    private init(defaults: UserDefaults) {
        self.defaults = defaults
        themeRawValue = defaults.string(forKey: Self.themeKey)
            ?? ThemeVariant.system.rawValue
        let storedPeakHold = defaults.double(forKey: Self.peakHoldKey)
        peakHoldSeconds = storedPeakHold > 0 ? storedPeakHold : 2.0
        hideMiniStepLane = defaults.bool(forKey: Self.hideStepLaneKey)
        // Bool defaults to false on first read; we want true.
        if defaults.object(forKey: Self.respectReduceMotionKey) == nil {
            respectReduceMotion = true
            defaults.set(true, forKey: Self.respectReduceMotionKey)
        } else {
            respectReduceMotion = defaults.bool(forKey: Self.respectReduceMotionKey)
        }
        // Bool defaults to false on first read; we want true.
        if defaults.object(forKey: Self.tooltipsEnabledKey) == nil {
            tooltipsEnabled = true
            defaults.set(true, forKey: Self.tooltipsEnabledKey)
        } else {
            tooltipsEnabled = defaults.bool(forKey: Self.tooltipsEnabledKey)
        }

        // Bool defaults to false on first read; we want true.
        if defaults.object(forKey: Self.showsMixerColumnKey) == nil {
            showsMixerColumn = true
            defaults.set(true, forKey: Self.showsMixerColumnKey)
        } else {
            showsMixerColumn = defaults.bool(forKey: Self.showsMixerColumnKey)
        }

        // New fields
        if let raw = defaults.string(forKey: Self.startupModeKey),
           let mode = StartupMode(rawValue: raw) {
            startupMode = mode
        } else {
            startupMode = .lastPattern
            defaults.set(StartupMode.lastPattern.rawValue, forKey: Self.startupModeKey)
        }

        defaultPresetBookmark = defaults.data(forKey: Self.defaultPresetBookmarkKey)

        if let data = defaults.data(forKey: Self.accentOverrideKey),
           let decoded = try? JSONDecoder().decode(AccentOverride.self, from: data) {
            accentOverride = decoded
        } else {
            accentOverride = .theme
        }

        let bpm = defaults.double(forKey: Self.defaultBPMKey)
        defaultBPM = bpm > 0 ? bpm : 120

        defaultGrooveStyle = defaults.string(forKey: Self.defaultGrooveStyleKey)
            ?? "Swing 65%"

        let steps = defaults.integer(forKey: Self.defaultStepCountKey)
        // The picker offers 16, 32 and 64; snap any other stored value
        // to the nearest of them (ties go to the lower).
        defaultStepCount = steps > 0
            ? [16, 32, 64].min { abs($0 - steps) < abs($1 - steps) } ?? 16
            : 16

        if defaults.object(forKey: Self.defaultMasterVolumeKey) == nil {
            defaultMasterVolume = 0.8
        } else {
            defaultMasterVolume = defaults.float(forKey: Self.defaultMasterVolumeKey)
        }

        if let data = defaults.data(forKey: Self.defaultEngineByTrackKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            defaultEngineByTrack = decoded
        } else {
            defaultEngineByTrack = [:]
        }

        if defaults.object(forKey: Self.defaultTrackGainKey) == nil {
            defaultTrackGain = 1.0
        } else {
            defaultTrackGain = defaults.float(forKey: Self.defaultTrackGainKey)
        }
        if defaults.object(forKey: Self.defaultPanSpreadKey) == nil {
            defaultPanSpread = 0.6
        } else {
            defaultPanSpread = defaults.float(forKey: Self.defaultPanSpreadKey)
        }
        if defaults.object(forKey: Self.defaultTimbreDriftKey) == nil {
            defaultTimbreDrift = 0.15
        } else {
            defaultTimbreDrift = defaults.float(forKey: Self.defaultTimbreDriftKey)
        }
        if defaults.object(forKey: Self.safetyClipCeilingKey) == nil {
            safetyClipCeiling = -0.3
        } else {
            safetyClipCeiling = defaults.float(forKey: Self.safetyClipCeilingKey)
        }

        defaultExportFormat = defaults.string(forKey: Self.defaultExportFormatKey)
            ?? "WAV 16-bit"

        defaultExportMode = defaults.string(forKey: Self.defaultExportModeKey)
            ?? "Mix"

        // Bool defaults to false on first read; "false" is also the factory
        // default here, so a plain `bool(forKey:)` works without sentinel.
        defaultBypassFX = defaults.bool(forKey: Self.defaultBypassFXKey)

        defaultExportTail = defaults.string(forKey: Self.defaultExportTailKey)
            .flatMap(ExportTail.init(rawValue:)) ?? .loop

        defaultExportFolderBookmark = defaults.data(forKey: Self.defaultExportFolderBookmarkKey)

        if let raw = defaults.string(forKey: Self.knobDragSensitivityKey),
           let sensitivity = KnobDragSensitivity(rawValue: raw) {
            knobDragSensitivity = sensitivity
        } else {
            knobDragSensitivity = .medium
        }

        // Bool defaults to false on first read; we want true.
        if defaults.object(forKey: Self.doubleClickResetEnabledKey) == nil {
            doubleClickResetEnabled = true
            defaults.set(true, forKey: Self.doubleClickResetEnabledKey)
        } else {
            doubleClickResetEnabled = defaults.bool(forKey: Self.doubleClickResetEnabledKey)
        }

        chokeSameStep = defaults.string(forKey: Self.chokeSameStepKey)
            .flatMap(ChokeSameStep.init(rawValue:)) ?? .bothPlay
        patternPadClick = defaults.string(forKey: Self.patternPadClickKey)
            .flatMap(PatternPadClick.init(rawValue:)) ?? .selectAndQueue
        trackPaste = defaults.string(forKey: Self.trackPasteKey)
            .flatMap(TrackPasteMode.init(rawValue:)) ?? .rhythmAndSound

        lastPresetArtist = defaults.string(forKey: Self.lastPresetArtistKey) ?? ""

        recordingFolderBookmark = defaults.data(forKey: Self.recordingFolderBookmarkKey)
        // A stored empty prefix stays empty.
        recordingNamePrefix = defaults.string(forKey: Self.recordingNamePrefixKey) ?? "Polytope"
        recordingDateFormat = defaults.string(forKey: Self.recordingDateFormatKey)
            .flatMap(RecordingDateFormat.init(rawValue:)) ?? .dashed
        // Bool defaults to false on first read; we want true.
        if defaults.object(forKey: Self.recordingIncludesPresetNameKey) == nil {
            recordingIncludesPresetName = true
            defaults.set(true, forKey: Self.recordingIncludesPresetNameKey)
        } else {
            recordingIncludesPresetName = defaults.bool(forKey: Self.recordingIncludesPresetNameKey)
        }
        recordingFormat = defaults.string(forKey: Self.recordingFormatKey)
            .flatMap(RecordingFileFormat.init(rawValue:)) ?? .wav
    }

    /// Resolved theme variant. Falls back to `.system` if the persisted
    /// raw value doesn't map to a known variant.
    var themeVariant: ThemeVariant {
        ThemeVariant(rawValue: themeRawValue) ?? .system
    }

#if DEBUG
    /// Test factory: wipes the named suite and constructs a fresh instance.
    /// Production code uses `Preferences.shared`.
    static func makeForTesting(suiteName: String) -> Preferences {
        let suite = UserDefaults(suiteName: suiteName)!
        suite.removePersistentDomain(forName: suiteName)
        return Preferences(defaults: suite)
    }

    /// Test factory over a store the test already seeded (not wiped).
    static func makeForTesting(seededDefaults: UserDefaults) -> Preferences {
        Preferences(defaults: seededDefaults)
    }
#endif
}

/// Environment key for the shared Preferences object so views can pull it
/// without going through the singleton directly. Defaults to `.shared`.
private struct PreferencesEnvironmentKey: @preconcurrency EnvironmentKey {
    @MainActor
    static var defaultValue: Preferences { Preferences.shared }
}

extension EnvironmentValues {
    var preferences: Preferences {
        get { self[PreferencesEnvironmentKey.self] }
        set { self[PreferencesEnvironmentKey.self] = newValue }
    }
}

/// "Pattern pad click" (multiple patterns): what a plain click on a
/// pattern pad does while playing. Option-click does the other one; while
/// stopped any click only selects (`Preferences.patternPadClick`).
enum PatternPadClick: String, CaseIterable, Sendable {
    /// Plain click selects and queues; Option-click selects only.
    case selectAndQueue
    /// Plain click selects only; Option-click selects and queues.
    case selectOnly

    var displayName: String {
        switch self {
        case .selectAndQueue: return "Select and queue"
        case .selectOnly: return "Select only"
        }
    }
}

/// "Track paste" (multiple patterns): whether Cmd+V on a track pastes its
/// sound into the kit as well as its rhythm into the selected pattern
/// (`Preferences.trackPaste`, read by `SequencerEngine.pasteTrack`).
enum TrackPasteMode: String, CaseIterable, Sendable {
    case rhythmAndSound
    case rhythmOnly

    var displayName: String {
        switch self {
        case .rhythmAndSound: return "Rhythm and sound"
        case .rhythmOnly: return "Rhythm only"
        }
    }
}

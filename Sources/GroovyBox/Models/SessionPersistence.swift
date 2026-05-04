import Foundation
import os

/// Owns the `~/Library/Application Support/GroovyBox/last-session.groovy`
/// file that lets the app restore the user's pattern across launches.
/// Save trigger: `NSApplicationWillTerminate` (installed in
/// `GroovyBoxApp.init()`). Load trigger: `restoreOrSeed(into:preferences:)`
/// at launch, AFTER `applyDefaults` has run, so a missing or broken file
/// quietly falls through to the seeded defaults.
enum SessionPersistence {
    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "SessionPersistence")

    private static let fileName = "last-session.groovy"

    /// Resolved Application Support directory, creating it if needed.
    static func defaultDirectory() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true)
        let dir = support.appendingPathComponent("GroovyBox", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Encode the current pattern (and the params already held inside
    /// `PatternView`) and write to `dir/last-session.groovy`. Caller
    /// chooses `dir`: production passes `defaultDirectory()`; tests
    /// pass a temp directory.
    @MainActor
    static func save(patternView: PatternView, to dir: URL) throws {
        let preset = GroovyPreset.from(patternView: patternView)
        let data = try preset.encode()
        let url = dir.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            log.error("Failed to write last-session file: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Read and decode the last-session file. Throws on missing file or
    /// decode failure -- caller decides how to handle (typically: log
    /// and fall through to defaults).
    static func loadPreset(from dir: URL) throws -> GroovyPreset {
        let url = dir.appendingPathComponent(fileName)
        let data = try Data(contentsOf: url)
        return try GroovyPreset.decode(from: data)
    }

    /// One-shot launch flow. Decides whether to restore the last session,
    /// load the user's default preset, or leave the seeded defaults
    /// intact. Always returns; never throws -- failures fall through to
    /// the seeded-defaults path with a logged warning.
    @MainActor
    static func restoreOrSeed(into engine: SequencerEngine,
                              preferences: Preferences) {
        switch preferences.startupMode {
        case .blankPattern:
            return
        case .lastPattern:
            do {
                let dir = try defaultDirectory()
                let preset = try loadPreset(from: dir)
                engine.patternView.loadPreset(preset)
            } catch {
                log.info("No last-session file or load failed; using seeded defaults: \(String(describing: error), privacy: .public)")
            }
        case .defaultPreset:
            guard let bookmark = preferences.defaultPresetBookmark else {
                log.info("Default-preset mode but no bookmark; using seeded defaults")
                return
            }
            do {
                var stale = false
                // TODO(v0.8): if `stale` is true after the resolve below, re-create
                // the bookmark from the resolved URL and write it back to
                // `preferences.defaultPresetBookmark` to prevent eventual expiry.
                let url = try URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withSecurityScope],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale)
                let didStart = url.startAccessingSecurityScopedResource()
                defer {
                    if didStart { url.stopAccessingSecurityScopedResource() }
                }
                let data = try Data(contentsOf: url)
                let preset = try GroovyPreset.decode(from: data)
                engine.patternView.loadPreset(preset)
            } catch {
                log.info("Default preset load failed; using seeded defaults: \(String(describing: error), privacy: .public)")
            }
        }
    }
}

import Foundation
import os

/// File storage for sound presets: one `.groovysound` JSON file per
/// sound in `~/Library/Application Support/GroovyBox/Sounds/` (inside the
/// sandbox container; the GroovyBox folder name is intentional).
/// Every function takes the directory so tests can use a temp folder.
enum SoundLibrary {
    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "SoundLibrary")

    private static let maxFileNameLength = 100

    /// `.../Application Support/GroovyBox/Sounds`, created if needed.
    static func defaultDirectory() throws -> URL {
        let dir = try SessionPersistence.defaultDirectory()
            .appendingPathComponent("Sounds", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// File name for a display name: `sanitisedBaseName` plus the
    /// `.groovysound` extension.
    static func fileName(for name: String) -> String {
        sanitisedBaseName(name) + "." + SoundPreset.fileExtension
    }

    /// File base name for a display name: `/` and `:` become `-`,
    /// surrounding whitespace is trimmed, length is capped, empty becomes
    /// "Untitled". Shared with `PresetLibrary`.
    static func sanitisedBaseName(_ name: String) -> String {
        var base = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if base.count > maxFileNameLength {
            base = String(base.prefix(maxFileNameLength))
        }
        if base.isEmpty { base = "Untitled" }
        return base
    }

    /// Every decodable sound in `dir`, sorted by name (case-insensitive).
    /// Unreadable files are logged and skipped; a missing folder is empty.
    static func list(in dir: URL) -> [SoundPreset] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)) ?? []
        var presets: [SoundPreset] = []
        for url in urls where url.pathExtension == SoundPreset.fileExtension {
            do {
                presets.append(try SoundPreset.decode(from: Data(contentsOf: url)))
            } catch {
                log.error("Skipping unreadable sound \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
        return presets.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// True when saving `name` would replace an existing file.
    static func exists(named name: String, in dir: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: dir.appendingPathComponent(fileName(for: name)).path)
    }

    /// Write `preset` atomically, replacing any file with the same
    /// sanitised name. Callers confirm overwrites before calling.
    static func save(_ preset: SoundPreset, in dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName(for: preset.name))
        try preset.encode().write(to: url, options: .atomic)
    }
}

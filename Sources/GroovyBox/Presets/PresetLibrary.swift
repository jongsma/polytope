import Foundation
import os

/// A pattern preset in the user's Presets folder, as the PRESETS menu
/// lists it. `name` is the trimmed name inside the file, or the file name
/// when the file carries none.
struct UserPreset: Equatable, Sendable {
    let url: URL
    let name: String
    let artist: String?
}

/// File storage for user pattern presets: ordinary `.groovy` files in
/// `~/Library/Application Support/GroovyBox/Presets/` (inside the sandbox
/// container; the GroovyBox folder name is intentional). Modelled on
/// `SoundLibrary`; every function takes the directory so tests can use a
/// temp folder.
enum PresetLibrary {
    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "PresetLibrary")

    static let fileExtension = "groovy"

    /// `.../Application Support/GroovyBox/Presets`, created if needed.
    static func defaultDirectory() throws -> URL {
        let dir = try SessionPersistence.defaultDirectory()
            .appendingPathComponent("Presets", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// File name for a preset name, sanitised as `SoundLibrary` does.
    static func fileName(for name: String) -> String {
        SoundLibrary.sanitisedBaseName(name) + "." + fileExtension
    }

    /// Every decodable preset in `dir`, sorted by name (case-insensitive).
    /// Unreadable files are logged and skipped; a missing folder is empty.
    static func list(in dir: URL) -> [UserPreset] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)) ?? []
        var entries: [UserPreset] = []
        // Case-insensitive, as Finder and the Open panel match it.
        for url in urls where url.pathExtension.caseInsensitiveCompare(fileExtension) == .orderedSame {
            do {
                let preset = try GroovyPreset.decode(from: Data(contentsOf: url))
                let stored = preset.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let artist = preset.artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                entries.append(UserPreset(
                    url: url,
                    name: stored.isEmpty ? GroovyPreset.displayName(for: url) : stored,
                    artist: artist.isEmpty ? nil : artist))
            } catch {
                log.error("Skipping unreadable preset \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
        return entries.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// The file saving `name` would replace, or nil.
    static func existingFile(named name: String, in dir: URL) -> URL? {
        let url = dir.appendingPathComponent(fileName(for: name))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Write `preset` atomically under its sanitised name, replacing any
    /// file of that name. Callers confirm overwrites before calling. Throws
    /// `PresetLibraryError.emptyName` for a name that is empty once trimmed.
    @discardableResult
    static func save(_ preset: GroovyPreset, in dir: URL) throws -> URL {
        try saveReplacing(preset, in: dir).url
    }

    /// `save`, returning where a replaced preset went: another preset's
    /// file of that name moves to the Trash first, as Delete does, so a
    /// confirmed Replace can be undone from Finder. `rewriting` (a rename's
    /// own file) is rewritten in place. When the Trash is out of reach the
    /// file is overwritten, as before.
    static func saveReplacing(_ preset: GroovyPreset, in dir: URL,
                              rewriting: URL? = nil) throws -> (url: URL, trashed: URL?) {
        let name = preset.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { throw PresetLibraryError.emptyName }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName(for: name))
        var trashed: URL?
        if FileManager.default.fileExists(atPath: url.path),
           !(rewriting.map { sameFile($0, url) } ?? false) {
            var result: NSURL?
            if (try? FileManager.default.trashItem(at: url, resultingItemURL: &result)) != nil {
                trashed = result as URL?
            }
        }
        try preset.encode().write(to: url, options: .atomic)
        return (url, trashed)
    }

    /// Rename `entry`: rewrite the name inside the file and move it to the
    /// new name's file. The old file is removed only when it is a different
    /// file; a case-only rename on a case-insensitive disk keeps the file.
    /// Throws `PresetLibraryError.emptyName` (nothing changes) for an
    /// all-space name. Callers check `existingFile` and confirm first.
    @discardableResult
    static func rename(_ entry: UserPreset, to newName: String, in dir: URL) throws -> URL {
        try renameReplacing(entry, to: newName, in: dir).url
    }

    /// `rename`, returning where a replaced other preset went (`saveReplacing`).
    static func renameReplacing(_ entry: UserPreset, to newName: String,
                                in dir: URL) throws -> (url: URL, trashed: URL?) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PresetLibraryError.emptyName }
        var preset = try GroovyPreset.decode(from: Data(contentsOf: entry.url))
        preset.name = trimmed
        let (newURL, trashed) = try saveReplacing(preset, in: dir, rewriting: entry.url)
        if sameFile(entry.url, newURL) {
            // Same file, perhaps in another case: `save` rewrote it in place.
            // Bring the file name's case in line with the new name.
            if entry.url.lastPathComponent != newURL.lastPathComponent {
                let temp = dir.appendingPathComponent(UUID().uuidString + "." + fileExtension)
                try FileManager.default.moveItem(at: entry.url, to: temp)
                try FileManager.default.moveItem(at: temp, to: newURL)
            }
        } else {
            // The source's content lives on under the new name.
            try FileManager.default.removeItem(at: entry.url)
        }
        return (newURL, trashed)
    }

    /// Move `entry`'s file to the Trash, so a mistaken delete can be put
    /// back from Finder. Returns where it went. Callers confirm first.
    @discardableResult
    static func delete(_ entry: UserPreset) throws -> URL? {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: entry.url, resultingItemURL: &trashed)
        return trashed as URL?
    }

    /// True when `a` and `b` name the same file, by file identity, so it
    /// holds on case-insensitive and case-sensitive disks alike. Fresh URLs,
    /// so no cached resource value from before a write is read.
    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        func identity(_ u: URL) -> (any NSObjectProtocol & NSCopying & NSSecureCoding)? {
            let fresh = URL(fileURLWithPath: u.path)
            return (try? fresh.resourceValues(forKeys: [.fileResourceIdentifierKey]))?
                .fileResourceIdentifier
        }
        guard let ia = identity(a), let ib = identity(b) else { return false }
        return ia.isEqual(ib)
    }
}

/// Why a user preset could not be written.
enum PresetLibraryError: LocalizedError, Equatable {
    case emptyName

    var errorDescription: String? {
        switch self {
        case .emptyName: return "The preset needs a name."
        }
    }
}

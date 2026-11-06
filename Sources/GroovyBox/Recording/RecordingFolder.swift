import Foundation

/// Where takes go: the chosen folder (a security-scoped bookmark in
/// `Preferences.recordingFolderBookmark`) or the default
/// `~/Music/Polytope/Recordings`, resolved at each take's start.
enum RecordingFolder {
    /// The outcome of resolving the preference.
    struct Resolution: Equatable {
        let url: URL
        /// The chosen folder could not be used; `url` is the default.
        let fellBack: Bool
        /// `url` is a chosen folder, reached through a security scope.
        let isSecurityScoped: Bool
        /// A fresh bookmark when the stored one was stale; store it.
        let refreshedBookmark: Data?
    }

    /// `~/Music/Polytope/Recordings` (in the sandbox, the container's
    /// `Music`, a symlink to `~/Music`).
    static func defaultFolder(fileManager: FileManager = .default) -> URL {
        fileManager.urls(for: .musicDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Polytope", isDirectory: true)
            .appendingPathComponent("Recordings", isDirectory: true)
    }

    /// The folder for the next take. No bookmark: the default (created
    /// when needed). A bookmark that does not resolve, or resolves to a
    /// missing folder or one in the Trash: the default, `fellBack`. A
    /// chosen folder that was deleted is not recreated.
    static func resolve(bookmark: Data?, defaultFolder: URL,
                        fileManager: FileManager = .default,
                        resolver: (Data) throws -> (url: URL, isStale: Bool) = RecordingFolder.resolveBookmark)
        -> Resolution {
        func fallback(_ fellBack: Bool) -> Resolution {
            try? fileManager.createDirectory(at: defaultFolder, withIntermediateDirectories: true)
            return Resolution(url: defaultFolder, fellBack: fellBack, isSecurityScoped: false,
                              refreshedBookmark: nil)
        }
        guard let bookmark else { return fallback(false) }
        guard let (url, isStale) = try? resolver(bookmark) else { return fallback(true) }
        // The checks run inside the security scope: in the sandbox a chosen
        // folder is invisible to `fileExists` without it.
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var isDir: ObjCBool = false
        guard !url.standardizedFileURL.pathComponents.contains(".Trash"),
              fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return fallback(true)
        }
        let refreshed = isStale ? try? makeBookmark(for: url) : nil
        return Resolution(url: url, fellBack: false, isSecurityScoped: true, refreshedBookmark: refreshed)
    }

    /// Resolve a security-scoped bookmark.
    static func resolveBookmark(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale)
    }

    /// A security-scoped bookmark of a folder the user chose.
    static func makeBookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil,
                             relativeTo: nil)
    }

    /// The folder for display: symlinks resolved (the sandbox's `Music`),
    /// the real home folder shown as `~`.
    static func displayPath(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().path
        let home = realHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// The user's home folder, not the sandbox container.
    private static func realHomeDirectory() -> String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir)).resolvingSymlinksInPath().path
        }
        return NSHomeDirectory()
    }
}

extension Preferences {
    /// The Recording preferences' folder label: the folder resolved once
    /// (a refreshed bookmark is stored back, as `takeSettings` does), its
    /// display path, and a note when the chosen folder was not found. The
    /// view calls it when the bookmark changes, not on every body pass.
    func recordingFolderLabel(defaultFolder: URL,
                              resolver: (Data) throws -> (url: URL, isStale: Bool) = RecordingFolder.resolveBookmark)
        -> String {
        let resolution = RecordingFolder.resolve(bookmark: recordingFolderBookmark, defaultFolder: defaultFolder,
                                                 resolver: resolver)
        if let refreshed = resolution.refreshedBookmark { recordingFolderBookmark = refreshed }
        let path = RecordingFolder.displayPath(resolution.url)
        return resolution.fellBack ? "\(path) (chosen folder not found)" : path
    }

    /// The settings for a take starting now: the folder resolved (a
    /// refreshed bookmark is stored back), the naming and format choices.
    func takeSettings(defaultFolder: URL,
                      resolver: (Data) throws -> (url: URL, isStale: Bool) = RecordingFolder.resolveBookmark)
        -> TakeSettings {
        let resolution = RecordingFolder.resolve(bookmark: recordingFolderBookmark, defaultFolder: defaultFolder,
                                                 resolver: resolver)
        if let refreshed = resolution.refreshedBookmark { recordingFolderBookmark = refreshed }
        return TakeSettings(folder: resolution.url, fellBack: resolution.fellBack,
                            isSecurityScoped: resolution.isSecurityScoped, prefix: recordingNamePrefix,
                            includePreset: recordingIncludesPresetName, dateFormat: recordingDateFormat,
                            format: recordingFormat)
    }
}

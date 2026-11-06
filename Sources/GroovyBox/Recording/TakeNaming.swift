import Foundation

/// The fixed list of take-name date formats (no free-form pattern).
enum RecordingDateFormat: String, CaseIterable, Sendable {
    case dashed, compact, dayFirst

    var pattern: String {
        switch self {
        case .dashed: return "yyyy-MM-dd HH.mm.ss"
        case .compact: return "yyyyMMdd-HHmmss"
        case .dayFirst: return "dd-MM-yyyy HH.mm"
        }
    }

    /// `date` in this format, `en_US_POSIX`, the current time zone.
    func string(from date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = pattern
        return f.string(from: date)
    }
}

/// Take file names: `<prefix> <preset name> <date>.<ext>`, empty parts
/// dropped, a clash numbered " 2", " 3", ...
enum TakeNaming {
    /// A name part made safe for a file name: `/` and `:` become `-`,
    /// whitespace runs collapse to one space, leading dots and outer
    /// spaces are trimmed. May return "" (the part is then dropped).
    static func sanitised(_ part: String) -> String {
        var s = part.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        s = s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        while s.hasPrefix(".") { s.removeFirst() }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func baseName(prefix: String, presetName: String?, includePreset: Bool,
                         date: Date, format: RecordingDateFormat) -> String {
        let parts = [
            sanitised(prefix),
            includePreset ? sanitised(presetName ?? "") : "",
            format.string(from: date),
        ]
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// `folder/baseName.ext`, or the first free `baseName N.ext` from 2.
    static func uniqueURL(folder: URL, baseName: String, fileExtension: String,
                          fileManager: FileManager = .default) -> URL {
        var url = folder.appendingPathComponent(baseName).appendingPathExtension(fileExtension)
        var n = 2
        while fileManager.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(baseName) \(n)").appendingPathExtension(fileExtension)
            n += 1
        }
        return url
    }
}

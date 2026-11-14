import Foundation

/// An app build: marketing version components plus the build number, compared numerically.
struct BuildID: Comparable, Hashable, Sendable, CustomStringConvertible {
    let versionParts: [Int]
    let build: Int

    /// Builds before 1.0 are beta builds (TestFlight).
    var isBeta: Bool { (versionParts.first ?? 0) < 1 }

    /// Major and minor, e.g. [0, 9] for 0.9.2: the series What's New groups.
    var minorSeries: [Int] {
        let padded = versionParts + Array(repeating: 0, count: max(0, 2 - versionParts.count))
        return Array(padded.prefix(2))
    }

    /// "0.9".
    var minorSeriesString: String { minorSeries.map(String.init).joined(separator: ".") }

    /// "0.9.0".
    var versionString: String { versionParts.map(String.init).joined(separator: ".") }

    init(version: [Int], build: Int) {
        self.versionParts = version
        self.build = build
    }

    /// Parses a dotted-integer version and an integer build; nil if either is missing or malformed.
    static func parse(version: String?, build: String?) -> BuildID? {
        guard let version, let build, !version.isEmpty, !build.isEmpty,
              let buildNumber = Int(build) else { return nil }
        var parts: [Int] = []
        for piece in version.split(separator: ".", omittingEmptySubsequences: false) {
            guard let n = Int(piece), n >= 0 else { return nil }
            parts.append(n)
        }
        return BuildID(version: parts, build: buildNumber)
    }

    static func current(infoDictionary: [String: Any]?) -> BuildID? {
        parse(version: infoDictionary?["CFBundleShortVersionString"] as? String,
              build: infoDictionary?["CFBundleVersion"] as? String)
    }

    /// Parses the `description` form, e.g. "0.8.0 (4)".
    init?(storageString: String) {
        guard storageString.hasSuffix(")"), let open = storageString.lastIndex(of: "(") else { return nil }
        let version = storageString[..<open].trimmingCharacters(in: .whitespaces)
        let build = storageString[storageString.index(after: open)..<storageString.index(before: storageString.endIndex)]
        guard let parsed = BuildID.parse(version: version, build: String(build)) else { return nil }
        self = parsed
    }

    var description: String {
        "\(versionParts.map(String.init).joined(separator: ".")) (\(build))"
    }

    /// Version parts with trailing zeros dropped, so 0.8 == 0.8.0.
    private var normalizedParts: [Int] {
        var parts = versionParts
        while parts.last == 0 { parts.removeLast() }
        return parts
    }

    static func == (lhs: BuildID, rhs: BuildID) -> Bool {
        lhs.normalizedParts == rhs.normalizedParts && lhs.build == rhs.build
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(normalizedParts)
        hasher.combine(build)
    }

    static func < (lhs: BuildID, rhs: BuildID) -> Bool {
        let a = lhs.normalizedParts, b = rhs.normalizedParts
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y }
        }
        return lhs.build < rhs.build
    }
}

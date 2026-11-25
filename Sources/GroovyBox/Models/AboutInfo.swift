import Foundation

/// What Polytope > About Polytope shows: version and build from the bundle
/// (falling back to the newest release-notes build for an unbundled
/// `swift run`), whether it is a beta, the release date of this build's
/// release-notes entry, and the copyright. Pure: built from an Info
/// dictionary and the release notes.
struct AboutInfo: Equatable, Sendable {
    let build: BuildID?
    let isBeta: Bool
    /// "YYYY-MM-DD" of this build's `ReleaseNotes` entry; nil without one.
    let releaseDate: String?
    let copyright: String

    /// The bundle's `NSHumanReadableCopyright` (project.yml), used when the
    /// Info dictionary has none.
    static let copyrightFallback =
        "Copyright (c) 2026 Klaas-Jan Jongsma and Tonie van der Loon. All rights reserved."
    static let originLine = "Polytope began as a port of Groovy Box by ToneFreak Digital."
    static let feedbackLine = "Send feedback through TestFlight."

    /// "Version 0.9.2 (8)"; nil when the build is unknown.
    var versionLine: String? {
        build.map { "Version \($0.versionString) (\($0.build))" }
    }

    static func make(infoDictionary: [String: Any]?, notes: [ReleaseNoteEntry]) -> AboutInfo {
        let build = BuildID.current(infoDictionary: infoDictionary) ?? notes.first?.build
        let date = build.flatMap { b in notes.first { $0.build == b }?.date }
        return AboutInfo(build: build,
                         isBeta: build?.isBeta ?? false,
                         releaseDate: date,
                         copyright: infoDictionary?["NSHumanReadableCopyright"] as? String
                             ?? copyrightFallback)
    }

    /// The running app's About information.
    static let current = AboutInfo.make(infoDictionary: Bundle.main.infoDictionary,
                                        notes: ReleaseNotes.all)
}

/// The bundled `NOTICE` (licence and credits), shown by the About window's
/// Acknowledgements button. SwiftPM bundles a copy at
/// `Sources/GroovyBox/Resources/NOTICE` (`Bundle.module`); the Xcode app
/// bundles the repository's `NOTICE` (`Bundle.main`).
enum Acknowledgements {
    static var bundle: Bundle {
#if SWIFT_PACKAGE
        Bundle.module
#else
        Bundle.main
#endif
    }

    /// The NOTICE text, nil if the bundle has none.
    static func noticeText(in bundle: Bundle = Acknowledgements.bundle) -> String? {
        guard let url = bundle.url(forResource: "NOTICE", withExtension: nil) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

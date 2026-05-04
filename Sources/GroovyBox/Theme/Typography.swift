import SwiftUI

extension Font {
    /// Monospaced font tied to one of Apple's 11 semantic text styles.
    /// Auto-scales with the system Dynamic Type setting. New code uses
    /// this overload; the numeric overload below is deprecated and
    /// kept only for incremental migration.
    ///
    /// Mapping from old numeric sizes (used during the v0.7 migration):
    ///   8 pt -> .caption2
    ///   9 pt -> .caption
    ///   10 pt -> .footnote
    ///   11 pt -> .callout
    ///   12 pt -> .body
    ///   13 pt -> .subheadline
    ///   14 pt -> .headline
    ///   15 / 16 pt -> .title3
    ///   18 pt -> .title2
    static func mono(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .monospaced).weight(weight)
    }

    /// Deprecated -- migrate to the TextStyle overload above for Dynamic
    /// Type support. See the doc comment on the new overload for the
    /// size-to-style mapping.
    @available(*, deprecated, message: "Use mono(_:Font.TextStyle, weight:) for Dynamic Type support")
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

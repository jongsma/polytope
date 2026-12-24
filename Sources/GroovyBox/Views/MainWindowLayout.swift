import CoreGraphics

/// Width math of the main window: how narrow it may be with the mixer
/// column and the song panel open, and how it widens to that. Main actor:
/// some of its constants are views' own.
@MainActor
enum MainWindowLayout {
    static let gridHorizontalPadding: CGFloat = 24
    static let rowSpacing: CGFloat = 8
    static let chokeSlot: CGFloat = ChokeChip.size
    static let namePillWidth: CGFloat = 68
    static let muteSoloWidth: CGFloat = 22
    static let cellSpacing: CGFloat = 4
    static let stepsPerPage = CGFloat(GridPaging.pageSize)
    static let minimumCellWidth: CGFloat = 16
    /// The widest trigger tag (`EnvelopeTriggerTag.widestPossibleLabel`):
    /// the `fittingSize` width of its `EnvelopeTagChip` in an
    /// `NSHostingView`, rounded up to a whole point.
    static let tagColumnReserve: CGFloat = 101
    static let meterWidth: CGFloat = 56
    static let faderWidth: CGFloat = 104
    static let panWidth: CGFloat = 40
    static let mixerColumnWidth = meterWidth + 8 + faderWidth + 8 + panWidth
    static let songPanelTrailing: CGFloat = 24
    static let minimumHeight: CGFloat = 760

    /// The narrowest width at which a row fits with minimum step cells.
    /// The tag column is always counted, so setting an envelope trigger
    /// never moves the window minimum.
    static func requiredWidth(mixerShown: Bool, songPanelShown: Bool) -> CGFloat {
        let header = chokeSlot + rowSpacing + namePillWidth + rowSpacing
            + tagColumnReserve + rowSpacing + muteSoloWidth + rowSpacing
        let cells = stepsPerPage * minimumCellWidth + (stepsPerPage - 1) * cellSpacing
        var width = 2 * gridHorizontalPadding + header + cells
        if mixerShown { width += rowSpacing + mixerColumnWidth }
        if songPanelShown { width += SongPanel.width + songPanelTrailing }
        return width
    }

    /// The window's minimum width: the control bar's, or more when the
    /// rows need it.
    static func minimumWidth(mixerShown: Bool, songPanelShown: Bool) -> CGFloat {
        max(ControlBarLayout.minimumWindowWidth,
            requiredWidth(mixerShown: mixerShown, songPanelShown: songPanelShown).rounded(.up))
    }

    /// The frame a window narrower than `minimumWidth` takes: widened in
    /// place, moved left if it would pass the screen's right edge, and no
    /// wider than the screen, but never narrower than it was (a window
    /// already wider than the screen keeps its width). Nil when the window
    /// is already wide enough.
    static func widenedFrame(_ frame: CGRect, minimumWidth: CGFloat, visibleFrame: CGRect) -> CGRect? {
        guard frame.width < minimumWidth else { return nil }
        var result = frame
        result.size.width = max(frame.width, min(minimumWidth, visibleFrame.width))
        if result.maxX > visibleFrame.maxX {
            result.origin.x = max(visibleFrame.minX, visibleFrame.maxX - result.width)
        }
        return result
    }
}

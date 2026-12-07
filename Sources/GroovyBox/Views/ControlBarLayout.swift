import CoreGraphics

/// How much of the control bar shows in full at the window's width. The
/// bar gives way in a fixed order: first the status items (export, saved
/// take) shrink to an icon with a popover, then the volume slider folds
/// into the meter. The centre (transport, display, pads) never collapses.
enum ControlBarMode: Equatable, CaseIterable, Sendable {
    /// Everything in full.
    case full
    /// Status items as icons; the volume slider stays.
    case compactStatus
    /// Status items as icons and the volume slider behind the meter.
    case compact

    var showsCompactStatus: Bool { self != .full }
    var showsVolumeSlider: Bool { self != .compact }
}

/// The main window's width limits for the control bar. `ContentView` maps
/// its width to a `ControlBarMode` with `mode(forWidth:)`, so the toolbar
/// re-evaluates only when a threshold is crossed.
enum ControlBarLayout {
    /// The main window's minimum width: every bar control shows in full
    /// here (in `.compact` mode), none in the overflow menu.
    static let minimumWindowWidth: CGFloat = 1080
    /// From this width the status items show in full. Calibrated with
    /// `ControlBarFitTests` (2026-12-07): the smallest multiple of 20 at
    /// which the full forms at their widest (a finished export with a long
    /// folder name and the saved-take notice, 320 + 328 pt) sit left of
    /// the centred group without pushing it. They fit without overflow
    /// from about 1700 pt, but would shift the centre up to 2300 pt.
    static let fullStatusMinWidth: CGFloat = 2320
    /// From this width the volume slider shows; below it, the meter only.
    /// Calibrated: the smallest multiple of 20 at which the bar with
    /// compact status items and the slider fits (1020), so at every
    /// allowed window width the slider shows.
    static let volumeSliderMinWidth: CGFloat = 1020

    static func mode(forWidth width: CGFloat) -> ControlBarMode {
        if width >= fullStatusMinWidth { return .full }
        if width >= volumeSliderMinWidth { return .compactStatus }
        return .compact
    }
}

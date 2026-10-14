/// Drag-to-amount mapping for the assign-mode capture layer: the same
/// feel as a knob drag (200 pt per full travel, scaled by the drag
/// sensitivity preference); up is positive.
enum AssignAmountDrag {
    static func amount(start: Double, translationY: Double, sensitivity: Double) -> Double {
        let divisor = 200 * sensitivity
        return min(1, max(-1, start - translationY / divisor))
    }

    /// Vertical travel (pt) below which a drag that started on an
    /// unbound target counts as a click.
    static let clickTravel: Double = 4

    /// Amount to commit on drag end. A jittery click (an unbound target
    /// whose maximum vertical travel during the drag, `maxTravel`, stayed
    /// under `clickTravel`) binds at the click default
    /// `LFOBinding.defaultAmount` instead of about 0. Otherwise this is the
    /// plain drag mapping.
    static func finalAmount(start: Double, translationY: Double,
                            wasUnbound: Bool, maxTravel: Double,
                            sensitivity: Double) -> Double {
        if wasUnbound && maxTravel < clickTravel {
            return LFOBinding.defaultAmount
        }
        return amount(start: start, translationY: translationY, sensitivity: sensitivity)
    }
}

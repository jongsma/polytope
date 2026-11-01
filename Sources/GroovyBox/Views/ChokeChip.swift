import SwiftUI

/// Text for the choke group chip in the step grid and the CHOKE pulldown.
enum ChokeChipText {
    /// The chip's accessibility label, nil for group 0 (no chip).
    static func accessibilityLabel(group: Int) -> String? {
        group == 0 ? nil : "Choke group \(group)"
    }

    /// A CHOKE pulldown entry and its label value: "None" for 0, else the number.
    static func menuTitle(group: Int) -> String {
        group == 0 ? "None" : "\(group)"
    }
}

/// The small round chip left of a track's name pill in the step grid,
/// showing the track's choke group. A track with no group keeps an empty
/// slot of the same width, so the names line up. Not interactive: the
/// group is set with the CHOKE pulldown.
struct ChokeChip: View {
    let group: Int

    /// Diameter of the chip and width of the empty slot, in points.
    static let size: CGFloat = 16

    private var size: CGFloat { Self.size }

    var body: some View {
        if let fill = ChokeChipPalette.color(group: group),
           let label = ChokeChipText.accessibilityLabel(group: group) {
            Text("\(group)")
                .font(.mono(.caption2, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: size, height: size)
                .background(Circle().fill(fill))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
        } else {
            Color.clear
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

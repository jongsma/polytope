import SwiftUI

/// One row in the routing window sidebar. Status chips: enabled dot,
/// name, rate label (Hz or sync division, or "off"), and binding-count
/// chip. "off" turns `Color.pink` while the LFO has bindings
/// (`ModSourceStatus.sidebarWarns`).
struct LFOSidebarRow: View {
    let index: Int
    let lfo: LFO

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(lfo.enabled ? Color.accentColor : Color.secondary.opacity(0.3))
                .frame(width: 8, height: 8)

            Text("LFO \(index + 1)")
                .font(.mono(.callout, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(rateLabel)
                .font(.mono(.footnote))
                .foregroundStyle(ModSourceStatus.sidebarWarns(canFire: ModSourceStatus.canFire(lfo),
                                                              bindingCount: lfo.bindings.count)
                                 ? AnyShapeStyle(Color.pink) : AnyShapeStyle(.secondary))

            if !lfo.bindings.isEmpty {
                Text("\(lfo.bindings.count)")
                    .font(.mono(.footnote, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.secondary.opacity(0.2))
                    )
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
    }

    private var rateLabel: String {
        guard lfo.enabled else { return "off" }
        switch lfo.rateMode {
        case .free: return String(format: "%.2fHz", lfo.rateHz)
        case .sync: return lfo.division.displayName
        }
    }
}

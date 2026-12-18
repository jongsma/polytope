import SwiftUI

/// Pure decision logic for `OverflowRow`: given the content width, the
/// visible (viewport) width and the current scroll offset, which sides hide
/// content (so show an arrow and an edge fade there), and where one page
/// left or right lands. Kept free of SwiftUI so it is unit-tested.
struct OverflowRowState: Equatable {
    enum Direction { case leading, trailing }

    var contentWidth: CGFloat
    var viewportWidth: CGFloat
    /// Horizontal scroll offset: 0 at the start, `maxOffset` at the end.
    /// Rubber-band overscroll may push it briefly outside that range.
    var offset: CGFloat

    /// Content hidden by less than this counts as nothing hidden, so a
    /// sub-pixel offset never flashes an arrow or fade.
    static let epsilon: CGFloat = 1
    /// One page scrolls this fraction of the visible width, so the last
    /// sliver of the old view stays on screen as context.
    static let pageFraction: CGFloat = 0.9
    /// Spacing of the invisible scroll anchors `OverflowRow` lays under its
    /// content (macOS 14 has no point-based scroll position, so paging
    /// scrolls to the anchor nearest the target offset).
    static let anchorStride: CGFloat = 8

    var maxOffset: CGFloat { max(0, contentWidth - viewportWidth) }

    private var clampedOffset: CGFloat { min(max(offset, 0), maxOffset) }

    /// Content is hidden off the leading (left) edge.
    var hiddenLeading: Bool {
        maxOffset > Self.epsilon && clampedOffset > Self.epsilon
    }

    /// Content is hidden off the trailing (right) edge.
    var hiddenTrailing: Bool {
        maxOffset > Self.epsilon && maxOffset - clampedOffset > Self.epsilon
    }

    /// The offset one page in `direction`, clamped to the content ends.
    func pageTarget(_ direction: Direction) -> CGFloat {
        let step = viewportWidth * Self.pageFraction
        let raw = direction == .trailing ? clampedOffset + step : clampedOffset - step
        return min(max(raw, 0), maxOffset)
    }

    /// Number of scroll anchors laid out under the content; their total
    /// width never exceeds the content, so they cannot widen it.
    var anchorCount: Int {
        max(1, Int((contentWidth / Self.anchorStride).rounded(.down)))
    }

    /// Anchor whose leading edge is nearest `target`. A target within one
    /// stride of either end snaps to that end. A target at the end
    /// takes the last anchor (at or past `maxOffset`; the scroll view clamps
    /// it), so rounding never stops a few points short and leaves the
    /// trailing arrow showing.
    func anchorIndex(for target: CGFloat) -> Int {
        let last = anchorCount - 1
        if maxOffset > 0, target >= maxOffset - Self.anchorStride, target * 2 >= maxOffset { return last }
        if target < Self.anchorStride { return 0 }
        let index = Int((max(target, 0) / Self.anchorStride).rounded())
        return min(max(index, 0), last)
    }
}

/// A horizontal row that may be wider than its space (the Sound tab's knob
/// row, the FX row). It scrolls by trackpad or horizontal wheel as before;
/// while the pointer is over it, a small chevron button fades in at each
/// edge that hides content and pages the row by about one visible width,
/// animated. Each hiding edge also fades the content out as a "more" hint.
/// A row that fits shows neither. See docs/UI_GUIDELINES.md, "Overflowing
/// horizontal rows".
struct OverflowRow<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    /// Own id type, so a `ForEach` id inside `content` (an Int offset, say)
    /// can never match a paging target.
    private struct ScrollAnchor: Hashable { let index: Int }

    @State private var contentWidth: CGFloat = 0
    @State private var viewportWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static var space: String { "OverflowRow.viewport" }
    private static var fadeWidth: CGFloat { 48 }

    private var state: OverflowRowState {
        OverflowRowState(contentWidth: contentWidth, viewportWidth: viewportWidth, offset: offset)
    }

    var body: some View {
        let state = self.state
        let space = Self.space
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    anchors(count: state.anchorCount)
                    content
                        .onGeometryChange(for: CGRect.self) { geo in
                            geo.frame(in: .named(space))
                        } action: { frame in
                            contentWidth = frame.width
                            offset = -frame.minX
                        }
                }
            }
            .coordinateSpace(.named(space))
            .onGeometryChange(for: CGFloat.self) { geo in
                geo.size.width
            } action: { width in
                viewportWidth = width
            }
            // Mask cuts the ScrollView's alpha directly so the edge content
            // fades smoothly whatever the theme background (theme.mantle is
            // near-transparent on the System theme, so an overlay gradient
            // barely shows there). Applied to the ScrollView only, so the
            // arrow buttons stay opaque.
            .mask(edgeFadeMask(state))
            .overlay(alignment: .leading) {
                arrow(.leading, visible: hovering && state.hiddenLeading, proxy: proxy)
            }
            .overlay(alignment: .trailing) {
                arrow(.trailing, visible: hovering && state.hiddenTrailing, proxy: proxy)
            }
        }
        .onHover { hovering = $0 }
    }

    /// Invisible, non-interactive markers every `anchorStride` points: the
    /// targets `ScrollViewReader.scrollTo` pages to. 1 pt tall so they never
    /// add height to the row.
    private func anchors(count: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                Color.clear
                    .frame(width: OverflowRowState.anchorStride, height: 1)
                    .id(ScrollAnchor(index: i))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func edgeFadeMask(_ state: OverflowRowState) -> some View {
        HStack(spacing: 0) {
            LinearGradient(
                colors: [state.hiddenLeading ? .clear : .black, .black],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: Self.fadeWidth)
            Rectangle().fill(Color.black)
            LinearGradient(
                colors: [.black, state.hiddenTrailing ? .clear : .black],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: Self.fadeWidth)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: state.hiddenLeading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: state.hiddenTrailing)
    }

    private func arrow(
        _ direction: OverflowRowState.Direction,
        visible: Bool,
        proxy: ScrollViewProxy
    ) -> some View {
        let label = direction == .leading ? "Scroll left" : "Scroll right"
        return Button {
            page(direction, proxy: proxy)
        } label: {
            Image(systemName: direction == .leading ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.primary)
                .frame(width: 20, height: 28)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .tooltip(label)
        .padding(.horizontal, 4)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: visible)
    }

    private func page(_ direction: OverflowRowState.Direction, proxy: ScrollViewProxy) {
        let state = self.state
        let index = state.anchorIndex(for: state.pageTarget(direction))
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
            proxy.scrollTo(ScrollAnchor(index: index), anchor: .leading)
        }
    }
}

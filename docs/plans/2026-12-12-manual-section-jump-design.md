# Manual: a section link on a short page does not move to the section

Status: specced 2026-12-12 (user bug report), one Loop queue item (small).

## The bug

In the manual window, clicking a section in the sidebar (for example About this manual > What's New) leaves the page at the top: the section is not brought to the top of the view. `ManualWindow.detail` scrolls with `proxy.scrollTo(anchor, anchor: .top)`, which is correct, but when a page is shorter than the window (About this manual fits whole on screen), there is nothing to scroll, so nothing moves and the reader cannot tell which section was meant. Long pages work.

## Fix (one sensible way)

Give the page content enough trailing space that any section, the last one included, can scroll to the top: a bottom spacer as tall as the visible detail height (read with a `GeometryReader` or `onGeometryChange` on the scroll view; no hard-coded height), so `scrollTo(..., anchor: .top)` always lands. Nothing else in the layout changes. A brief highlight of the target heading is not part of this item.

## Done when

A test (unit-level on the layout helper, or an `NSHostingView` test in the style of `ControlBarFitTests`) shows that for a page shorter than the window the requested section's heading ends at the top of the visible area after a section jump; long pages behave as before; the full suite passes. Hand check is not needed beyond the batch test: open About this manual and click each section.

# Manual section jump on a short page: plan

Spec: `docs/plans/2026-12-12-manual-section-jump-design.md`.

## Change

`ManualWindow.detail` adds a clear spacer under the page content, inside the
scrolled content but outside the page's padded `VStack`, just tall enough that
the page's last scroll target can reach the top:
`max(0, visibleHeight - (pageHeight - lastTargetTop))`, 0 for a page without a
target. All three are measured with `onGeometryChange`: the scroll view's
height, the padded page `VStack`'s height (it carries
`.coordinateSpace(.named("manualPage"))`) and the last target's
`frame(in: .named("manualPage")).minY`. The last target is the last block with
a scroll id: a section heading or a heading with its own `{#anchor}` (a "?"
anchor can sit below the last section). Because the spacer is outside the
measured page, it never feeds back into its own height. Block spacing and
padding are unchanged.

## Test

`ManualSectionJumpTests` (new, `.serialized`, enabled only with a window
server like `ControlBarFitTests`): hosts the real `ManualWindow` in an
`NSWindow` (`isReleasedWhenClosed = false`), asks for a section and reads the
heading's text view (each manual `Text` is selectable, so AppKit backs it with
a view whose accessibility value is the string) against the detail scroll
view's clip bounds. Cases:

- About this manual's last section lands at the top (red before the fix: 661
  pt below the top, the page scrolls only its 82 pt of overflow; green after:
  8 pt, the heading's own top padding), and that landing is the page's maximum
  scroll offset, so End and the scroller stop where the last section's jump
  lands.
- A middle section of About (red 431 pt, green 8 pt).
- A cold open: the section is asked for before the window exists (the "?"
  path), and lands at the top.
- A long page (In depth: drums) gets no extra space: its document ends at its
  last text plus the 24 pt padding.
- A page opened without a jump stays at scroll origin 0.

## Rulings

1. **Direct layout test on a real window, not a pure helper.** The spacer
   height is the scroll view's height, nothing to compute, so a helper test
   would prove nothing. Cost if wrong: the window test is slower and may be
   flaky on layout timing; mitigated by polling until two reads agree (capped),
   as `ControlBarHarness` does. Fallback is a helper plus one integration
   assertion.
2. **Heading found as its selectable-text `NSView`.** The hosting view's
   accessibility tree is empty in a test process, but `.textSelection(.enabled)`
   backs each `Text` with an AppKit view reporting its string as accessibility
   value, in document coordinates. Cost if wrong: a macOS update drops that
   view and the test cannot find the heading; it then fails loudly (heading not
   found), not silently.
3. **Spacer only as tall as needed.** `max(0, visible - (page - lastTargetTop))`
   lets the last scroll target reach the top and no further; long pages get 0.
   A first version used the full visible height on every page and left a
   wholly blank view at the end of each page (End key, scroller, fling), long
   pages too. Cost if wrong: if a heading below the measured last target
   gained a scroll id without being counted (`lastTargetIndex`), that heading
   could not reach the top on a short page; the rule counts both section ids
   and `{#anchor}`s, as `ManualBlockView` does.
4. **Measured with `onGeometryChange`**, the page and its last target in a
   named coordinate space on the padded page. Cost if wrong: on resize the
   spacer lags a frame; harmless.
5. **Async test, polled by count.** The jump runs in
   `DispatchQueue.main.async`, which a synchronous main-actor test spinning
   `RunLoop.run` starves (the scroll ran only after the test ended), so the
   test awaits `Task.sleep`. Polls are counted, not timed: in the full suite
   other main-actor tests held the main thread for two minutes and a
   wall-clock cap expired before the jump. Cost if wrong: a slow machine makes
   the suite wait up to 60 polls on failure; no false pass, since the check is
   on the final position.

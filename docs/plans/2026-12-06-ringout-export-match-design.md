# RING OUT export matches playback up to N

Date: 2026-12-06. Status: done 2026-12-06 (plan `docs/plans/2026-12-06-ringout-export-match-plan.md`): the cause was the tests' playback reference, which cut its last callback at N; the export already matched playback.

## Intent

An export should sound exactly like playback. In a RING OUT export the block that reaches the pattern end `N` differs from playback when block-rate modulation (a track's FREQ LFO, also a square LFO at amount -0.5) changes value inside that block while a tail still sounds: max difference about 0.025, before `N`, where nothing should differ yet. Found 2026-11-23; `OfflineRenderTests.sampleHoldExportMatchesPlayback` was loosened to compare only up to the last block boundary before `N` (`M = N / blockSize * blockSize`) to step around it.

## Where it starts

`OfflineRender.renderRingOut` calls `swapToSilentAtNextBoundary()` before the block that reaches `N`: the pattern is swapped for a copy with every step off, adopted at the step boundary at `N`. Samples before `N` in that block should equal playback, but do not when modulation changes there. Likely suspects (unconfirmed): something adopted at block start instead of at the boundary (state derived from the pattern swap, `needsSwap`), or modulation / envelope state that depends on the pattern's hits. Finding the cause is the first step of the item.

## Goals

- Samples `0..<N` of a RING OUT export equal live playback (within the existing 1e-4 tolerance) with block-rate modulation landing in the block that reaches `N`.
- Remove the workaround in `sampleHoldExportMatchesPlayback` (compare through `N`) and add a test for the square-LFO case (amount -0.5, quarter notes) from the original report.

## Non-goals

- Anything after `N` (the tail itself is by design not playback: playback would retrigger step 0).
- LOOP and dry exports (they already match).
- Free-running and S&H LFOs differing between exports (by design).

## Approaches

- **Fix the cause in the render path (chosen).** Whatever is adopted early in the boundary block moves to the boundary, so the samples before it are untouched.
- **Split the boundary block at `N` in the export.** Rejected: it would change the export's block grid against playback, which moves every block-rate modulation point after it, the very thing this fix is about.

## Constraints

- Audio-thread rules hold if the fix touches the callback (zero allocations, `AudioThreadSafetyTests`).
- LOOP, dry and existing RING OUT goldens / bit-identity tests stay green; playback output is unchanged unless the cause is in the shared render path, in which case playback must stay bit-identical on the existing render tests.
- If the cause turns out to be inherent (playback itself is block-size dependent there and no export can match it), the item becomes `[?]` with the explanation for the user instead of a forced fix.
- Interacts with Multiple patterns (that item also changes how the playing pattern is swapped), so this item goes first in the queue.

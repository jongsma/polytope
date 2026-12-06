# Batch report: loop/batch-2026-12-06

Branch: `loop/batch-2026-12-06`, base `9536144` (main, 2026-12-06).
Queue: RING OUT export matches playback up to N; Multiple patterns (Check: hand); Song mode (Check: hand).

## Items

### RING OUT export matches playback up to N -- done
Exports were already right: the tests compared them against a playback reference that stopped its last audio callback exactly at the pattern end, which real playback never does, so a moving LFO looked different there. The tests now compare against playback in whole callbacks, the loosened S&H test checks all the way to the pattern end, and a square-LFO case was added. No app code changed, so nothing to hear.
Rulings:
- The cause is the tests' reference, not the render path (export vs whole-callback playback measured bit-identical on 0..<N for 3 S&H seeds and the square LFO); no `Sources/` change, a deviation from the design's presumed render-path fix. If wrong: only a different playback model (another device buffer size) would differ, and block-rate LFOs differ per buffer size anyway.
- New `playback` test helper instead of changing `live` (another test needs `live`'s exact frame counts).
- The other three RING OUT-through-N comparisons (filter sweep, envelopes, MONO) switched to `playback` too.
- No release note or manual change (nothing user-visible).
Check: none (covered by the tests).

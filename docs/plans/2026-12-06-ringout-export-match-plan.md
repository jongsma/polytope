# RING OUT export matches playback up to N -- plan

Spec: `docs/plans/2026-12-06-ringout-export-match-design.md`. Item in `TODO.md` "Loop queue".

**Goal:** a RING OUT export equals playback on samples `0..<N` within 1e-4 when block-rate modulation lands in the block that reaches `N`, proven for the S&H case (`sampleHoldExportMatchesPlayback`, its compare-to-M workaround removed) and a new square-LFO case (amount -0.5, quarter notes).

## Step 1 of the design: the cause (found before planning)

The design asks to find the cause first. It is not in the render path; it is in the test's playback reference.

- `accumulateLFOs` evaluates every LFO once per block, at the block end: `position.gridSteps(afterFrames: frameCount)` (`SequencerCallback.swift`). The filter then ramps to that value over the block.
- Playback renders whole device callbacks (512 frames in the tests, `EngineRig.render`). The export renders whole `OfflineRender.blockSize` (512) blocks on the same grid from Play. The block that reaches `N` (N = 88208 at the test tempo, `N % 512 = 144`) runs from `M = 87552` to `M + 512`, so in both the LFO for that block is evaluated at `M + 512`, past `N`, where a quarter-note S&H / square has already moved.
- The test helper `OfflineRenderTests.live(_:samples:)` renders `min(512, samples - done)` frames per callback, so `live(rig, samples: N)` cuts its last callback to 144 frames and evaluates the LFO at `N` instead. That is not what playback does, and that is the whole difference.
- Measured with a throwaway probe (not committed): export vs `live` cut at `N`: max diff 2.3e-5 / 1.5e-6 / 3.1e-5 for the three S&H seeds and 0.0252 for the square LFO (amount -0.5, quarter); export vs playback in whole 512-frame callbacks, compared on `0..<N`: **0.0 for all four** (bit-identical).

So no render-path change is needed and none is made; the design's constraint "playback output is unchanged" holds trivially, and the cause is not inherent (the export does match playback). The fix is a correct playback reference.

## Global Constraints

- Do not change `Sources/` at all: the export already matches playback bit for bit (measured). Audio-thread rules are untouched.
- Tolerance stays `<= 1e-4` (the Done when), compared on samples `0..<N` exactly, left and right.
- The S&H test keeps its three seeds (`sampleHoldSeeds`), its audibility and per-beat-peak checks and its "new Play draws new levels" half unchanged.
- Do not change the existing `live(_:samples:)` helper: `exportLeavesLiveStateAlone` calls it back to back (`before`, then `after`) and relies on it rendering exactly `samples` frames. Add a new helper instead.
- Tests use Swift Testing; `OfflineRenderTests` is `@MainActor`. Never render with unseeded randomness (CLAUDE.md Gotcha): the S&H rig reseeds with fixed seeds; the square LFO has no randomness.
- A new test must be shown to fail without the fix: run it once against the old reference (`live(rig, samples: N)`) and note in the report that it went red (square: about 0.025 > 1e-4), then use the new helper.
- No emojis. Commit prefix `test:`.

## Task 1: playback reference in whole callbacks, S&H through N, square-LFO test, docs

**Files:** `Tests/GroovyBoxTests/OfflineRenderTests.swift`, `Tests/GroovyBoxTests/EnvelopeExportTests.swift`, `Tests/GroovyBoxTests/MonoRenderTests.swift`, `docs/testing.md`, `docs/plans/2026-12-06-ringout-export-match-design.md` (status line only).

1. In `OfflineRenderTests`, right after `live(_:samples:)`, add:

```swift
    /// Playback from Play through `samples` in whole callbacks of
    /// `OfflineRender.blockSize` (512), the export's block grid; the last
    /// callback runs past `samples` and is trimmed. Block-rate modulation (LFOs) is evaluated at each block's
    /// end, so a reference whose last callback is cut at `samples` is not
    /// playback: compare an export through `N` against this, not `live`.
    static func playback(_ rig: EngineRig, samples: Int) -> (l: [Float], r: [Float]) {
        let blocks = (samples + 511) / 512
        let out = live(rig, samples: blocks * 512)
        return (Array(out.l[0..<samples]), Array(out.r[0..<samples]))
    }
```

2. In `sampleHoldExportMatchesPlayback`: remove the comment block about the block that reaches N and the `let M = ...` line; replace `Self.live(rig, samples: N)` with `Self.playback(rig, samples: N)`; compare `0..<N` (left and right, `<= 1e-4`, message `"seed \(seed)"`). Nothing else in the test changes.

3. Add a test after `sampleHoldExportMatchesPlayback`:

```swift
    @Test("RING OUT equals playback through N with a square LFO moving in the block that reaches N")
    func squareLFOExportMatchesPlaybackThroughN() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.filterOn = true; $0.filterFreq = 800 }
            e.lfos[0].shape = .square
            Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: -0.5, sync: .quarter)
        }
        Self.primeLiveFiltersForRingOut(rig.engine)
        let N = 16 * Self.stepSamples(rig)
        // The case needs N inside a block, so the LFO moves in the block
        // that reaches N while the step-12 tail sounds.
        #expect(N % OfflineRender.blockSize != 0)
        let file = Self.export(rig, tail: .ringOut)[0]
        let liveOut = Self.playback(rig, samples: N)
        #expect(file.left.count > N)
        #expect(Self.peak(file.left[(12 * Self.stepSamples(rig))..<N]) > 0.01, "the step-12 tail sounds")
        #expect(Self.maxDiff(Array(file.left[0..<N]), liveOut.l) <= 1e-4)
        #expect(Self.maxDiff(Array(file.right[0..<N]), liveOut.r) <= 1e-4)
        // Guard: the case lands. A reference cut at N (the old workaround's
        // cause) differs, so the LFO really moves in the block that reaches N.
        let rig2 = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.filterOn = true; $0.filterFreq = 800 }
            e.lfos[0].shape = .square
            Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: -0.5, sync: .quarter)
        }
        Self.primeLiveFiltersForRingOut(rig2.engine)
        let cut = Self.live(rig2, samples: N)
        #expect(Self.maxDiff(cut.l, liveOut.l) > 1e-3, "the LFO moves in the block that reaches N")
    }
```

   (Build the rig with one small local closure or helper used for both rigs rather than duplicating the setup, if that reads better.)

3b. Switch the other RING OUT-through-N comparisons to the correct reference, so no test keeps the cut one: `ringOutMatchesLiveStart` (`OfflineRenderTests`, `Self.live(rig, samples: N)` -> `Self.playback(rig, samples: N)`), `EnvelopeExportTests.ringOutEqualsPlayback` (`O.live(rig, samples: N)` -> `O.playback(rig, samples: N)`) and `MonoRenderTests.exportFollowsMono` (`Offline.live(rig, samples: N)` -> `Offline.playback(rig, samples: N)`). Their assertions and tolerances stay as they are.

   Red check (report it, do not commit it): temporarily use `Self.live(rig, samples: N)` in place of `Self.playback` and run the test; it must fail on the maxDiff lines (expected about 0.025). Then restore `playback`.

4. `docs/testing.md`, the `OfflineRenderTests` row: after "RING OUT's first N samples equal it, filter sweep included;" add "with an S&H or a square LFO moving in the block that reaches N, through N against playback in whole callbacks (`playback`);".

5. Design status line (line 3 of the design): change to `Date: 2026-12-06. Status: done 2026-12-06 (plan \`docs/plans/2026-12-06-ringout-export-match-plan.md\`): the cause was the tests' playback reference, which cut its last callback at N; the export already matched playback.`

6. Run the full `swift test` (includes `AudioThreadSafetyTests` and every render / export suite); all green. Commit `test: RING OUT compared to playback through N`.

**Done when (task):** the S&H test compares `0..<N` with no `M`, the square test exists and passes, its red check failed against the cut reference, `Sources/` is unchanged (`git diff --stat` touches only the five files).

# PITCH delay CPU at GRAIN 20: plan

Spec: `docs/plans/2026-12-12-perf-and-gate-design.md`, "Item B". Base: `fa9e04e` (loop branch
`loop/batch-2026-12-12`). Scope: `Sources/GroovyDSP/PitchShift.cpp` only.

Done when (TODO): the PITCH bench at GRAIN 20 reads p99 <= 0.1221 ms and mean <= 0.0820 ms (median of three
interleaved release runs against the base); GRAIN 60 not worse; sound within -90 dB of today (the delay fixtures
pass); zero audio-thread allocations.

## Base measurement

Release bench (`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter pitchShiftCpp`), three
runs at `fa9e04e`:

| run | GRAIN 20 mean / p99 (ms) | GRAIN 60 mean / p99 (ms) |
|-----|--------------------------|--------------------------|
| 1   | 0.0820 / 0.1268          | 0.0543 / 0.0902          |
| 2   | 0.0841 / 0.1263          | 0.0563 / 0.0917          |
| 3   | 0.0838 / 0.1258          | 0.0557 / 0.0887          |

Median: GRAIN 20 mean 0.0838, p99 0.1263; GRAIN 60 mean 0.0557, p99 0.0902. The bar is not met at base.

## Profile

A standalone C++ harness (the bench's six units and input, `gdsp_pitchshift_process` called directly, built with
the release flags `-Os -std=c++20 -fno-exceptions -fno-rtti -ffp-contract=off`) reads the same numbers as the
bench. `-Os` is what `swift build -c release` passes to GroovyDSP (read from the build's `common-args.resp`),
and it is also the Xcode Release default, so the bench and the shipped app use the same level. Findings:

- With the splice search disabled the six units cost 0.041 ms per block at either GRAIN: the per-sample loop is
  about half of the GRAIN 20 mean, the search the other half (and most of the p99: at 44.1 kHz a GRAIN 20
  channel splices every 441 samples, so about one block in six has two splices per channel).
- Time Profiler (xctrace, inlined frames resolved): per-sample loop 47%, coarse `dot1x4` loads and
  arithmetic 26%, coarse scoring and energy slide 14%, refine 8%.
- The per-sample loop at `-Os` keeps both channels' state on the stack: the `for (ci = 0; ci < 2)` loop is not
  unrolled, so `p->ch[ci]` (and any local array of it) is indexed memory, and `lp`, the heads and the
  high-pass state go through a store and a reload every sample, on the `lp` recursion's critical path. It also
  if-converts the MIX ramp ternary, `mix0 == mix1 ? mix0 : mix0 + ... / float(frames)`, so two `fdiv`s
  (the MIX ramp and the hoisted gain ramp) run every sample and are thrown away.
- Experiments in the harness (output hashed over every sample, both channels): hoisting the state into a
  local `Lane[2]` array: bit identical, about 3% off the loop (still indexed). Vectorising the coarse
  `sqrt` / `div` four wide, or sliding all coarse energies in a pass of their own: bit identical, no gain
  (slightly slower). Two channels unrolled into an always-inline per-channel step with the state in two
  separate locals, and the MIX ramp under a real branch: bit identical, GRAIN 20 mean -11%, p99 -7%, the
  loop alone -21% (`-Os`; the plan review measured -9.5% / -6.3% at `-O2`). Expected at the bench: about 3%
  under the bar on p99 and about 9% under it on mean, so machine noise matters (Ruling 8).

## Change

One task, `Sources/GroovyDSP/PitchShift.cpp`, the per-sample loop of `gdsp_pitchshift_process`:

1. A `Lane` struct (buffer pointer, write count, both head delays, `lp`, `hx`, `hy`, `hpMix`, `satMix`) with
   `loadLane` / `storeLane` against `PitchShiftChannel`, and `readAt(buf, w, mask, d)`: `readLinear`'s
   arithmetic on the locals (same expressions, same order).
2. A `Block` struct of the block constants and a `stepChannel(Lane &, float *io, i, inHead, wIn, wOut, mix,
   step, const Block &, int64_t &clamps)`, `always_inline` and `GDSP_NONBLOCKING`, holding the per-channel body
   unchanged (read both heads, `lp`, the plain or saturating feedback, write the ring and its mirror, the
   output, advance and clamp both heads).
3. The sample loop holds `lane0`, `lane1`, `centre`, `phi`, `cosPhi`, `sinPhi`, `inHead` and a local clamp
   count, calls `stepChannel` for left then right, and computes the MIX ramp only when `mix0 != mix1`. At a
   wrap it writes the lanes, `centre` and the clamp count back to the struct, runs the placement exactly as
   before (it reads `c.w`, `c.buf`, `c.d`), and reloads the lanes. At block end everything is written back.
   `phi`, `cosPhi`, `sinPhi` and `inHead` are not written back at a wrap because `place` does not read them;
   a comment at that site says so.
4. `readLinear` and `writeSample` have no callers left and are removed; `readAt`'s comment describes it on
   its own. The loop comment names the cause found in the disassembly: the two-channel loop is not unrolled,
   so the per-channel state is indexed memory with a store and reload per sample, and the MIX ramp ternary
   is if-converted into a per-sample `fdiv`.

Nothing in the search changes. No allocation, no new state, no new file.

## Rulings

1. **Bit identical, no sound change.** The rewrite keeps every expression and its evaluation order; only where
   the values live changes. Proven by the harness hash (default and a varied run: FDBK 1.15 / 0.5 flips, MIX
   ramps, modulated TIME, SHIFT +7 / -5) and by the stored delay fixtures, which on the recording Mac check
   every sample's bit pattern (`exactHash`, debug build only: all PITCH entries are `macos-arm64-debug`, and the
   release fixture families hold no PITCH case). The plan review's differential harness (`rv/diff.cpp` in the
   scratchpad: block sizes 1 to 4096, FDBK 0 to 1.2 and NaN, SHIFT 0 and +-24, GRAIN and TIME extremes,
   resets, the backstop, non-finite input, four sample rates; it hashes output, the struct state after every
   block and the ring) covers the paths the bench harness does not, and is rerun on the committed file
   against `fa9e04e` at `-O2` and `-Os`. Cost if wrong: a fixture fails; the change is reverted, not
   re-recorded (the item allows -90 dB, but nothing here should move a bit, so a move is a bug).
2. **Left before right, as before.** The ring writes and the head updates (d[0] then d[1]) keep their order;
   clamps are counted in a local and added to `p->clamps` before each placement and at block end, so the
   total is the same at every point anything reads it. Cost if wrong: only the debug clamp counter
   (`gdsp_debug_pitchshift_stats`) could differ; `PitchShiftContractTests` pins it.
3. **Write-back before the placement.** `place` reads the struct (`c.w`, `c.buf`, `c.d[1 - in]`) and writes
   `p->splices`, `p->searches`, `p->maxAbsOffset`; the lanes and `centre` are stored first and reloaded after,
   so the placement sees exactly the state it saw before. Cost if wrong: a stale head or write count changes
   the splice, which the fixtures catch.
4. **The MIX ramp under a real branch.** `if (mix0 != mix1) { mix = ...; }` computes the same value when
   ramping and `mix0` otherwise (the old ternary yields `mix0` when equal). Cost if wrong: none for the sound
   (same value), only CPU if the compiler if-converts it again.
5. **`always_inline` on the channel step.** Needed for the state to be split into registers at `-Os` (the
   release C++ level); `GDSP_NONBLOCKING` on it so `-Wfunction-effects` checks the body. Cost if wrong: the
   speed-up disappears in a build whose inliner declines; the bench shows it.
6. **Search unchanged.** The search experiments were bit identical but did not pay; the loop change alone
   clears the bar with margin, so no sound-neutral search change is added. Cost if wrong: none; a later
   item could still take the search.
7. **Bench constant unchanged.** The `pitchShiftCpp` baseline (`0.0843` / `0.0562`) is a 1.5x ceiling; a faster
   unit passes it. Not re-based in this item. Cost if wrong: the ceiling is looser than it could be.
8. **A near miss is judged on interleaved runs, not reopened.** If the median p99 lands between 0.118 and
   0.125 ms, rerun the interleaved A / B and judge against the same-session base; if it still misses the
   absolute bar, the item goes to `[?]` with the figures rather than reopening the search under time
   pressure. Cost if wrong: an item that is a measurement artefact is marked open.

## Verification

Fixtures (debug, exact hash): `DelayFixtureTests`, `DelayLaneFixtureTests`, the PITCH tests
(`PitchShiftContractTests`, `PitchShiftLoudInputTests`, `PitchShiftRunawayTests`, `PitchHandleTests`); the
full `swift test`; `AudioThreadSafetyTests`; the differential harness at `-O2` and `-Os` on the committed file;
release `ReleaseFidelity|ReleaseFixtureOrphan` (regression only: it holds no PITCH case); emoji scan; no
new files, so no xcodegen. Bench: three interleaved release runs of the full `StreamingBenchmark`, A =
`fa9e04e` against B = HEAD, each built in its own worktree; a case slower in every pair gets a reversed-order
rerun.

## As built

Commits: `b0a7595` (the change, as planned; the plan review's fixes folded in: `readLinear` and `writeSample`
removed, `kSatGain` at namespace scope, the wrap comment) and `b2e6381` (the code review's comment wording).
Search untouched.

**Sound: bit identical.** The differential harness on the committed file against `fa9e04e`, at `-O0`, `-O2`
and `-Os`: equal hashes (output, struct state after every block, ring), equal clamp / splice / search totals
(40 seeds x 600 blocks: `18867aff111aeeb7`, 3109589 / 710184 / 166482; 150 seeds x 300 blocks at `-O2` and
`-Os`: `e816bf4be09aff1d`). Bench harness hashes equal to the base (GRAIN 20 `a9f99e1c7946da63`, GRAIN 60
`1ac140796117aacb`, varied run `8bd45b7e752fa347`). The debug delay fixtures pass with their exact hashes.

**Tests.** Full `swift test`: 3101 tests in 294 suites pass; `AudioThreadSafetyTests` 74 pass; release
`ReleaseFidelity|ReleaseFixtureOrphan` 13 pass, 0 differing; no new files (no xcodegen); emoji scan clean.

**Bench.** Three interleaved release runs of the full `StreamingBenchmark`, A = `fa9e04e`, B = `b2e6381`
(each built in its own worktree, A1 B1 A2 B2 A3 B3), PITCH delay case:

| run | A GRAIN 20 mean / p99 | B GRAIN 20 mean / p99 | A GRAIN 60 mean / p99 | B GRAIN 60 mean / p99 |
|-----|-----------------------|-----------------------|-----------------------|-----------------------|
| 1   | 0.0797 / 0.1190       | 0.0733 / 0.1157       | 0.0530 / 0.0835       | 0.0453 / 0.0796       |
| 2   | 0.0796 / 0.1181       | 0.0753 / 0.1208       | 0.0531 / 0.0837       | 0.0470 / 0.0835       |
| 3   | 0.0797 / 0.1185       | 0.0742 / 0.1175       | 0.0532 / 0.0840       | 0.0462 / 0.0813       |
| median | 0.0797 / 0.1185    | 0.0742 / 0.1175       | 0.0531 / 0.0837       | 0.0462 / 0.0813       |

GRAIN 20 mean -6.9% (0.0742, bar 0.0820), p99 0.1175 (bar 0.1221); GRAIN 60 mean -13%, p99 -3%. This
session's base already read under the bar (0.0797 / 0.1185, against 0.0838 / 0.1263 in the earlier base
runs): machine state moves these figures by several percent between sessions. The p99 gain in the bench
(-0.8% median, one pair +2.3% with a 0.226 ms max outlier) is smaller than in the standalone harness (-7%);
the mean gain holds in every pair.

Other cases: one was slower in every pair, `Waveguide Diffusion sends` (+0.3, +1.6, +4.7%; untouched code). A
reversed-order rerun (B1 A1 B2 A2 B3 A3, `GROOVY_BENCH_ONLY`) reads it equal (0.0, +0.07, +0.07%): noise. The
whole-app `Waveguide PITCH sends` case was mixed in the main runs (-4.1, +5.3, +5.9%) and faster in every
reversed pair (-1.0, -1.1, -5.5%).

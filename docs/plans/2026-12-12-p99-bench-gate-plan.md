# p99 benchmark gate: plan

Spec: `docs/plans/2026-12-12-perf-and-gate-design.md`, item A. Branch `item/p99-bench-gate` off `loop/batch-2026-12-12`.

## Tasks

1. `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`, `measure(name:)`: the whole-callback assertion `cpuMax / budgetMs < 0.25` becomes `cpuP99 / budgetMs < 0.25` (message names p99). The `BENCH ... thread CPU | mean | p99 | max` line is unchanged, so the max stays printed. `measure` returns `(mean, cpuP99)` instead of `(mean, cpuMax)` (no caller reads the second field).
2. The other `#expect`s in the bench target, checked for max-based bars:
   - `StreamingBenchmarkTests` "Waveguide envelopes": mean against 1.5x the "Waveguide all filters" mean. Mean-based; left.
   - Calibration latency: `m.first <= 50` ms is the worst drag-to-first-publish over the drag (a max), with one rerun on a spike. Left: it is a latency bar, not a CPU gate, the spec does not cover it, it already reruns once, and it has not been a recurring red line.
   - PITCH delay C++: mean against 1.5x baseline; max only printed. Left.
   - `gdsp_filter_process` and soft-clip micro benchmarks: print only.
   - `ReleaseFidelity`: bit-identity and coverage checks, no timing. Left.
3. Overload proof: a temporary, uncommitted busy loop inside the timed region of `measure` (thread CPU, every block, about 30 % of the 11.6 ms budget), run on one case with `GROOVY_BENCH_ONLY`; the run must fail on the p99 line. Then revert and rerun the same case green.
4. Docs: `groovy-verify` step 6 (max report-only, p99 hard 25 % bar, judge mean and p99), `docs/testing.md` (the gate sentence and the two "known noisy max" notes), CLAUDE.md benchmark line (it does not mention the gate; checked, no change unless it does), TODO.md: tick the two "Benchmark max gate" lines with "(2026-12-12: p99 gate)". The Loop queue entry is not ticked here.
5. Gate: `swift build`, full `swift test`, three consecutive release runs of `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter "StreamingBenchmark|ReleaseFidelity"`; record pass / fail and the worst p99 % per run below.

## Tests

- The bench target itself: three consecutive green release runs.
- The overload run (task 3) going red on the p99 line, shown below.

## Rulings

1. The overload hook is a temporary local edit, not a committed env var or hook. The spec says "a test-only load, not committed", and a committed branch inside the timed region would itself sit in the measured code. Cost if wrong: re-proving the gate later needs the same five-line local edit again; no product cost.
2. The calibration-latency bar (`m.first <= 50` ms, a worst-of-drag) stays as is. Cost if wrong: if it turns out to flake like the CPU max did, it needs its own item; it already reruns once on a spike.
3. p99 uses the existing index `sorted[Int(count * 0.99)]` (the value the `BENCH` lines already print), so the gate matches the printed number. Cost if wrong: with 20 000 timed blocks p99 is the 200th-worst block and the index choice moves it by one block; negligible.
4. If a case's p99 is genuinely over 25 % in a run, the item stops and reports it; the bar is not raised. Cost if wrong: none (it only delays the item).

## As built

- Code: the assertion in `measure(name:)` is now `cpuP99 / budgetMs < 0.25`; `measure` returns `(mean, cpuP99)`. No other bench `#expect` changed (task 2).
- Docs: `groovy-verify` step 6, `docs/testing.md` (gate sentence, the "known noisy max" note, the "top" ladders note, the envelopes note), `docs/engines/FILTERS.md` "Tests" (the worst-case note), TODO.md (two lines ticked). CLAUDE.md's benchmark line does not mention the gate; unchanged.
- Overload proof (temporary busy loop to 3.5 ms thread CPU per block, `GROOVY_BENCH_ONLY=Waveguide`, reverted): red on the p99 line:
  `BENCH Waveguide thread CPU | mean 30.15% | p99 30.15% | max 30.31%`
  `Expectation failed: cpuP99 / budgetMs < 0.25 ... Waveguide: whole-callback CPU p99 30.15% of the budget`
- `swift build` passed; full `swift test`: 3018 tests in 278 suites passed.
- Three consecutive release runs (`StreamingBenchmark|ReleaseFidelity`, 50 whole-callback cases each), all green, no failing case:

  | Run | Result | Worst p99 (case) | Worst max (report-only) |
  |-----|--------|------------------|-------------------------|
  | 1 | pass | 23.39 % (Waveguide screams switching top) | 26.86 % (ladders switching top) |
  | 2 | pass | 23.42 % (Waveguide screams switching top) | 25.86 % (screams switching top) |
  | 3 | pass | 23.54 % (Waveguide screams switching top) | 26.12 % (all ladders steady) |

  Every run would still have failed the old max gate. The worst p99 sits about 1.5 points under the bar, steady across the runs (23.39-23.54 %); next worst is "Waveguide ladders switching top" at about 21.4 %.

### Review fixes (Fable review)

- "Waveguide screams switching top": its p99 here (23.39-23.54 %) is about 2 points above the older TODO figures (20.6-21.4 %), leaving about 1.5 points of margin under the bar. Cause not investigated (could be work since those runs or run-to-run session drift; see the CLAUDE.md gotcha on sessions differing by several percent). `docs/engines/FILTERS.md` now says about 23.5 %.
- Committed proof of the gate: the percentile and the bar are pure helpers (`StreamingBenchmarkTests.p99(_:)`, `cpuBar = 0.25`), used by `measure` with the timed region unchanged. `p99GateOnSyntheticBlocks` (bench target, no rendering, not behind `GROOVY_BENCH`, so it runs in every plain `swift test`, which builds the bench target too) checks 20 000 synthetic blocks: 199 over the bar pass, 200 fail, one 100x block leaves the p99 alone. Against a deliberately broken helper returning the max it went red (the 199 case and the spike case failed); with the real helper it is green. This replaces ruling 1's "re-prove by hand" cost for the percentile and bar logic; the uncommitted busy-loop run still proved the whole path end to end.

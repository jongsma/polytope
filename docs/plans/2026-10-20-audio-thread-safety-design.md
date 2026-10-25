# Audio-Thread Safety Fixes -- Design

**Date:** 2026-10-20
**Status:** implemented on feat/audio-thread-safety
**Branch:** `feat/audio-thread-safety` (stacked on `feat/scream-filter`, see Results)
**Source:** `docs/plans/2026-10-20-code-audit.md` (Summary 2 and 5, "Concerns found on the way")

## Why

The code audit found that the live render callback still breaks the
project's audio-thread rule ("nothing may allocate, lock, bridge to
Objective-C ... inside the callback", `CLAUDE.md`). None of this changes the
sound; each can cause an occasional dropout or, in one case, memory
corruption. The user agreed to fix these first, before the cleanup pass.

## What is wrong (verified in the code)

1. **Locks and a full pattern copy every block.** The callback in
   `SequencerEngine.swift` (around :246-247 and :278) calls
   `patternView.needsSwap`, `patternView.snapshot` and `clearSwap()`, each an
   `OSAllocatedUnfairLock.withLock` (`PatternView.swift` :87-107). The UI
   thread holds the same lock while it copies `pending` into the snapshot on
   every edit, so the render thread can wait on the UI. `snapshot` returns a
   whole `SequencerPattern` by value every block (about 40 reference-count
   operations), and on a swap the old pattern's arrays can be freed on the
   audio thread.
2. **A dictionary created on the audio thread.** `chokeGroups`
   (`SequencerCallback.swift` :7-11) is a global with a closure initialiser:
   its one-time setup and `Dictionary` allocation run on first use, which is
   inside the callback at the first step of playback. `initBridge` already
   warms seven other globals for this reason, but not this one.
3. **No frame-count clamp.** The callback's scratch buffers (`trackBufL/R`,
   `masterL/R`, `SequencerEngine.swift` :37-42) hold 1024 floats and
   `sequencerRender` writes `frameCount` samples into them. A device that asks
   for more than 1024 frames per slice would write past the end.
4. **`DispatchQueue.main.async` from the callback.** On every step change the
   callback dispatches a block to the main queue (`SequencerEngine.swift`
   :282) to publish `currentStep`; dispatching allocates a block on the audio
   thread. (Found while checking 1-3; not in the audit list.)

## Goals

- The callback takes no lock, allocates nothing, frees nothing and dispatches
  nothing, on every path including the first step of playback and a pattern
  swap.
- A pattern edit still reaches the audio thread at the next step boundary,
  as today; no edit is lost when the user edits faster than steps arrive.
- Any `frameCount` the system delivers is handled without overrun.
- The step indicator in the UI keeps updating as today.
- Sound unchanged: every pinned fingerprint and every existing test passes
  untouched.

## Design (Claude's calls, for review)

1. **Pattern hand-off by double buffer.** Two `SequencerPattern` slots are
   allocated once at engine init (stable storage, for example an
   `UnsafeMutablePointer<SequencerPattern>` of two). The UI thread writes the
   edited pattern into the slot the audio thread is not using and then
   publishes the slot index with an atomic store. At a step boundary the
   callback reads the index atomically and renders from that slot in place
   (passed `inout`, never copied), then stores an acknowledgement. The UI
   only writes into a slot after the callback has acknowledged it no longer
   uses it; an edit arriving before the acknowledgement marks the pattern
   dirty and is published on the next UI tick. Old arrays are therefore only
   ever released on the UI thread.
   - **Atomics:** the package targets macOS 14, and Swift's `Synchronization`
     `Atomic` needs macOS 15, so the atomics come from the existing C++
     target (`std::atomic` behind a few `GDSP_NONBLOCKING` C functions in
     `GroovyDSP.h`, for example a load / store / exchange on an `int32`), or
     another lock-free primitive the builder can justify on macOS 14. No new
     dependency.
2. **`chokeGroups` as a fixed array.** A `[Int]` (or a fixed-size buffer)
   of choke targets per track, -1 for none, built from `Const.tracks` at
   engine init and passed to the callback like the other scratch state.
3. **Frame clamp.** Size every callback scratch buffer to `GDSP_MAX_FRAMES`
   (4096, what the C++ voice pool already assumes) and, if the system ever
   asks for more, render in chunks of at most that size within one callback
   (or, if chunking is disproportionate, clamp and zero the remainder; the
   builder documents which, and why).
4. **Step indicator without dispatch.** The callback stores the current step
   in an atomic; the UI reads it from its existing 30 Hz meter poll
   (`MeterUiState`) and updates `currentStep` on the main thread.

## Tests

- A test that runs the real callback path (`sequencerRender` driven the way
  the engine drives it) under the zero-allocation counter across a pattern
  swap, the first step of playback (choke group lookup) and many blocks:
  zero allocations on the audio side.
- Edits during playback: a burst of edits faster than the step rate reaches
  the audio thread as the last edit, none lost, none torn (a test that
  publishes from one thread while rendering on another and checks that each
  rendered step matches a complete published pattern).
- A render with `frameCount` larger than 1024 (for example 4096 and 5000)
  produces finite output with no overrun (Address Sanitizer run or a guard
  pattern around the buffers) and matches rendering the same span in 512-frame
  slices.
- The step indicator still advances (`currentStep` reaches the expected step
  after N steps of rendering plus a poll).
- Every existing test and pinned fingerprint passes unchanged.

## Non-goals

- The cleanup pass (dead code, duplication, test speed, the other
  optimisations in the audit): a separate change after this one.
- Delay / reverb parameter synchronisation (already a TODO item).
- Any DSP or sound change.

## Docs

`CLAUDE.md` (audio pipeline: how patterns reach the audio thread now),
`docs/testing.md`, `TODO.md` (close the audit item), and a note in the
2026-04-01 thread-safety plan and the post-B5 plan that their "no lock on the
audio thread" claim is now true.

## Results

Implemented 2026-10-20 on `feat/audio-thread-safety`, commits `a633947`, `3862eda`, `07b9554`. Full suite after the last commit: 1317 tests in 142 suites pass, no pinned value changed.

### What changed

- Patterns reach the callback through two pre-allocated slots and two C atomics (`GDSPAtomic`); the three `OSAllocatedUnfairLock`s and the per-block pattern copy are gone. All 27 `needsSwap` writers plus the `bpm` setter call `PatternView.publish()`.
- Groove sample offsets are computed on the UI side at publish.
- The step indicator is an atomic read by the 30 Hz poll; the `DispatchQueue.main.async` is gone.
- `chokeTargets` is a fixed table built at engine init (the lazy global `chokeGroups` is deleted).
- Scratch buffers are `GDSP_MAX_FRAMES` (4096); `sequencerRender` renders larger requests in chunks.
- A debug-only malloc counter (`gdsp_malloc_counter_begin` / `_end`) backs `AudioThreadSafetyTests`.
- Callback-written engine state is `@ObservationIgnored`: an observed `_modify` takes the registrar's lock. The counter cannot see this (re-observing `position` still counts 0); it is justified by the lock.

### Measured (malloc + free events on the calling thread)

| path | before | after |
|---|---|---|
| first block (step 0, hihat + openhat, default LFOs) | 114 (110 in a second run) | 0, and 0 over about 345 further blocks |
| pattern swap block | 3 in `sequencerRender` (groove `map`); 10 per swap block through the engine hand-off | 0 (4 consecutive swaps, both slots) |
| step change | 24 per `DispatchQueue.main.async` call (5-6 per step change in the engine test) | 0 (20 step changes) |
| preset load swap (new BPM, all tracks) | allocated | 0 |
| first block after stop, edit, restart | allocated | 0 |
| resumed blocks after an export pause | 40 and 66 | 0 and 0 |

The 114 first-block events were about 105 from the Observation key paths of `LFO` (`tick`, `enabled`, `polarity`) and 5 from the lazy `chokeGroups` initialiser. Removing the `enabled` / `polarity` reads from the warm-up makes the test fail with 40 allocations.

### Bugs found

- Lost edit in the old hand-off: an edit published between the callback's snapshot read and `clearSwap()` was dropped. `editBurstNotLost` failed 2 of 3 runs on the old code (kick gain not 0.5); it passes 15 of 15 runs on the new one.
- A 5000-frame callback trapped (`Index out of range`) because the scratch buffers held 1024 samples. Fixed by 4096-sample buffers and chunking; the 4096 and 5000-frame callbacks equal rendering the same span in 4096-frame chunks bit for bit, and equal 512-frame callbacks for the test pattern. An Address Sanitizer run of `largeFirstBlock` is clean.
- A swap to a shorter pattern while playing past its end trapped on the audio thread (`track.steps[position.step]` out of range). Fixed with `position.step %= stepCount` at the swap; test `shorterPatternSwapMidPlay`.

### Deviations from the design

- The `LFO` `@Observable` key-path warm-up was not in the plan. It was needed for the first block to allocate nothing, and the list is coupled to the observed properties by convention only (follow-up in `TODO.md`).
- The shorter-pattern crash fix and the meter timer in `.common` run-loop modes were added in a fix round after the Task 2 review (commit `07b9554`). The timer was in default mode, so the poll, and with it the step indicator and the dirty-edit flush, paused during menu and slider tracking.
- The branch is stacked on `feat/scream-filter` (`f760758`) rather than started from `main` after the filter merge, because the user asked to build before listening to the filters. Merge with the stacked-branch method in `CLAUDE.md`; if the filters need retuning, this branch needs a rebase.
- The by-value `sequencerRender(pattern:pendingPattern:needsSwap:)` stays for existing tests and the benchmark; it still copies and allocates on a swap.

### Final fix wave (whole-branch review)

- Compound edits published intermediate patterns. With two slots only the first `publish()` of a multi-setter edit landed and the rest went dirty, so the next step boundary played a complete but intermediate state for one step: an undo across a length change played the resized pattern without its restored rows, and a brush onto a Euclidean row played the Manual conversion without the brushed cell. Fixed by publishing once per outermost edit: `PatternView.edit` runs its body through a new `batch`, inside which `publish()` only sets a flag, and the outermost exit publishes. `SequencerEngine.apply` (undo / redo), `pasteTrack` and `PatternView.applyDefaults` are wrapped in `batch`. Test `compoundEditPublishesOnce` (fails 4 expectations before the fix, passes after; 0 mallocs on the render side).
- The by-value `sequencerRender`'s default `chokeTargets` is a built-once global (`defaultChokeTargets`, warmed by `warmAudioThreadGlobals`) instead of a per-call allocation.
- The dead scratch-buffer resize loop in `prepareTransport` is removed (the buffers are allocated at `GDSP_MAX_FRAMES` in init).
- `SequencerPattern.grooveOffsetSamples` is documented as valid only in a `PatternHandoff` slot.
- Malloc counter: `gPreviousLogger` is a `std::atomic`, stored before `malloc_logger` is published, and a `begin()` that loses the install claim waits for a ready flag set after the hook store.

### Known limits

- An edit made while the previous publish is unacknowledged reaches the audio up to one poll (33 ms) plus one step later than before.
- The malloc counter's logger install race and `gPreviousLogger` ordering race are fixed in the final fix wave (see above).
- `LFO.bindings` and the export-pause `isPlaying` state are open follow-ups in `TODO.md`.

### Benchmark

`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`, 25 cases, mean / p99 / max as % of the 11.61 ms budget, baseline `a633947` against three runs after the changes. Means and p99 match the baseline within noise (for example Waveguide 5.20 / 6.03 mean / p99 at baseline, 5.20-5.24 / 6.02-6.07 after; FM4Op heavy 13.72 / 16.07, then 13.71-13.73 / 16.06-16.10; Waveguide all ladders 14.66 / 15.99, then 14.65-14.66 / 15.94-15.99). Of four runs (baseline and three after), two failed the `max < 25%` gate on a single-block outlier: the baseline on "VOSIM heavy" (27.0%) and the second run after on "Waveguide all ladders" (thread CPU max 35.4%). This is the known max-gate flake (see `TODO.md`), present at baseline. The benchmark drives the by-value path, so it measures the shared core's pointer refactor, not the hand-off. No regression.

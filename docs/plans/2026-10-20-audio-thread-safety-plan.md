# Audio-Thread Safety Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the live render callback lock-free, allocation-free, free-free and dispatch-free, and safe for any frame count, with the sound unchanged.

**Architecture:** A debug-only malloc/free counter (C++, thread-local) proves the Swift + C++ callback path clean. Lock-free C atomics in GroovyDSP carry a pattern-slot index, its acknowledgement and the current step between threads. The pattern moves through two pre-allocated slots; choke groups become a fixed array; scratch buffers grow to `GDSP_MAX_FRAMES` with chunked rendering.

**Tech Stack:** Swift 6, C++20 (GroovyDSP), Swift Testing.

**Spec:** `docs/plans/2026-10-20-audio-thread-safety-design.md`

## Global Constraints

- Build on a new branch from `main` after `feat/scream-filter` is merged.
- Sound unchanged: every existing test and pinned fingerprint passes untouched.
- No new dependency; the package targets macOS 14 (Swift `Synchronization.Atomic` needs macOS 15, so atomics come from the GroovyDSP C++ target as `GDSP_NONBLOCKING` C functions).
- Callback rule (`CLAUDE.md`): no lock, allocation, free, Objective-C bridging or dispatch on the audio thread, on every path including the first step of playback and a pattern swap.
- Scratch buffers sized to `GDSP_MAX_FRAMES` (4096); larger `frameCount` rendered in chunks of at most 4096 within one callback.
- No edit lost: the last edit made reaches the audio thread at a following step boundary.
- Commits `fix:` / `test:` / `docs:`, first line < 70 chars, ending with exactly `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` and `Claude-Session: https://claude.ai/code/session_01KoqXyt3VqoVvgieLD8rW4Q`. No emojis.

## Review Focus

1. Stop and restart playback, then edit: the first step after a restart must not allocate and must play the latest pattern. Pinned by `restartPlaysLatestEdit` (Task 2).
2. Preset load (the whole pattern replaced) while playing: arrives intact at a step boundary, no torn mix of old and new tracks. Pinned by `presetLoadArrivesWhole` (Task 2).
3. Export while playing (export pauses the engine): the slots and acknowledgement survive a pause and resume without a lost or stuck edit. Pinned by `swapSurvivesPause` (Task 2).
4. A 4096-frame first callback (some devices start large): no overrun and correct output. Pinned by `largeFirstBlock` (Task 1).
5. Choke behaviour unchanged (hihat chokes openhat). Pinned by the existing choke tests plus `chokeFromFixedTable` (Task 1).

---

### Task 1: Test counter, C atomics, fixed choke table, frame-size safety

**Files:**
- Modify: `Sources/GroovyDSP/AllocCounter.cpp`, `Sources/GroovyDSP/include/GroovyDSP.h` (new `gdsp_malloc_counter_begin/end` and atomics), `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (choke table; chunking), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (buffer sizes, choke table init)
- Test: new `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`

**Interfaces:**
- Produces (C): `void gdsp_malloc_counter_begin(void); int64_t gdsp_malloc_counter_end(void);` — counts every malloc and free (any language) on the calling thread, debug builds only (same `GDSP_ALLOC_COUNTER` gate; e.g. via the `malloc_logger` hook or a zone wrapper; builder's documented choice); `int32_t gdsp_atomic_load(const GDSPAtomic *); void gdsp_atomic_store(GDSPAtomic *, int32_t);` with `typedef struct { int32_t v; } GDSPAtomic;` backed by `std::atomic_ref` / acquire-release ordering, `GDSP_NONBLOCKING`.
- Produces (Swift): `chokeTargets: [Int]` (one entry per track, -1 for none) built once at engine init and passed to `sequencerRender` in place of the global `chokeGroups`.

- [ ] **Step 1: Write the failing tests:** `mallocCounterSeesSwiftAndC` (an `Array` allocation and a C++ `new` on the counting thread both counted; nothing counted on another thread); `firstStepNoAlloc` (a fresh engine-like render set-up driven through `sequencerRender` like `PipelineTests`: count 0 across the first block containing step 0 with a hihat and openhat hit); `chokeFromFixedTable` (hihat trigger fades openhat as before); `largeFirstBlock` (frameCount 4096 and 5000: finite, equals the same span rendered in 512-frame calls bit for bit); `atomicsRoundTrip` (store / load across two threads).
- [ ] **Step 2: Run** `swift test --filter AudioThreadSafetyTests` -> failures (missing symbols; first step allocates; 5000 overruns or mismatches).
- [ ] **Step 3: Implement** per Interfaces; buffers to 4096; chunk loop inside the callback for larger requests.
- [ ] **Step 4: Run** the suite filter, then the full `swift test` (every pin unchanged).
- [ ] **Step 5: Commit** (`fix: fixed choke table, 4096-frame buffers, malloc counter`).

### Task 2: Pattern double buffer and step indicator without dispatch

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (publish side; remove the three locks from the audio path), `SequencerEngine.swift` (two slots, callback hand-off, step atomic; remove `DispatchQueue.main.async`), `SequencerCallback.swift` (swap at step boundary by slot index), `Sources/GroovyBox/Sequencer/MeterUiState.swift` (poll reads the step atomic)
- Test: `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`

**Interfaces:**
- Consumes: `GDSPAtomic`, `gdsp_atomic_load/store`, `gdsp_malloc_counter_begin/end` (Task 1).
- Produces: `PatternView.publish()` (UI thread: writes `pending` into the free slot if the previous publish is acknowledged, else marks dirty; called where `needsSwap = true` is set today and from the UI poll to flush a dirty edit); the callback reads the published slot index at a step boundary, renders that slot `inout` without copying, and stores the acknowledgement; `SequencerEngine.currentStep` updated on the main thread from the atomic by the 30 Hz poll.

- [ ] **Step 1: Write the failing tests:** `swapNoAllocNoFree` (malloc counter 0 across a block that performs a swap); `editBurstNotLost` (publish 100 edits from a background thread while rendering; after the burst and two more steps the rendered pattern equals the last edit); `noTornPattern` (every rendered step's pattern equals one complete published pattern: give each publish a distinct signature across all tracks and check per step); `presetLoadArrivesWhole` (Review Focus 2); `restartPlaysLatestEdit` (Review Focus 1); `swapSurvivesPause` (Review Focus 3: stop rendering mid-publish, resume, the edit arrives); `stepIndicatorAdvances` (after N steps rendered and one poll, `currentStep` equals the rendered step; no `DispatchQueue` use from the callback, checked by the malloc counter staying 0 across step changes).
- [ ] **Step 2: Run** the suite filter -> failures (the swap and step dispatch allocate).
- [ ] **Step 3: Implement** per Interfaces and the spec's Design 1 and 4. Old slot contents are only replaced or released on the UI thread.
- [ ] **Step 4: Run** the suite filter, the full `swift test`, the release benchmark twice (`GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`; record every run), the Xcode build (exit status).
- [ ] **Step 5: Commit** (`fix: lock-free pattern hand-off and step indicator`).

### Task 3: Docs

**Files:** `CLAUDE.md` (audio pipeline: how patterns and the step reach and leave the audio thread), `docs/testing.md` (`AudioThreadSafetyTests`, the malloc counter), `TODO.md` (close the audit item), `docs/plans/2026-04-01-*thread-safety*` and the post-B5 plan (one-line note that "no lock on the audio thread" now holds), the spec (status, Results).

- [ ] **Step 1: Update** the docs listed; numbers from test runs and the benchmark.
- [ ] **Step 2: Commit** after a green full `swift test` (`docs: audio-thread safety results`).

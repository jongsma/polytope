# Live Recording Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Record button beside Play that streams the master output, exactly as heard, to a 24-bit 44.1 kHz WAV or AIFF take in the Recordings folder, with naming and folder settings in Polytope > Settings.

**Architecture:** The render callback stays glue: after `sequencerRender` has written the final (post soft clip) master into the output buffer, `SequencerEngine.renderBlock` hands the two channel pointers to `gdsp_rec_capture` (GroovyDSP, `GDSP_NONBLOCKING`), which multiplies by the master gain into a pre-allocated lock-free SPSC ring (2^19 frames) owned by C++. Swift keeps the consumer and the controller: `RecordingTap` wraps the opaque `GDSPRecorder`, a `LiveRecorder` (main actor) decides take start / stop, and one serial writer queue runs every take start, drain and end in order, streaming 24-bit PCM through a plain `TakeFileWriter` (FileHandle append, header sizes patched with `pwrite` at least once a second). The recorder handle lives on the engine for the app's lifetime, so it outlives engine start / stop.

**Tech Stack:** Swift 6, SwiftUI, C++20 (GroovyDSP, `std::atomic`), Foundation `FileHandle` + `pwrite`, AVFoundation (only to read takes back in tests), Swift Testing.

**Spec:** `docs/plans/2026-11-04-live-recording-design.md` (approved, with its Builder-check rulings). Read it with this plan.

## Global Constraints

- Nothing on the audio thread allocates, locks, dispatches or does file I/O; the callback only calls `gdsp_rec_capture`, a copy into the pre-allocated ring (`AudioThreadSafetyTests` with recording on). Layer rule: the producer side (ring storage, atomics, master gain, capture) is C++ in GroovyDSP; Swift does the consumer and the controller.
- Recording must not change the sound or add latency: the tap reads the output buffer, never writes it.
- Takes: stereo, 24-bit integer PCM, 44.1 kHz (`Const.sampleRate`), WAV (`.wav`) or AIFF (`.aiff`).
- Default folder `~/Music/Polytope/Recordings`, created when needed. Default prefix `Polytope`.
- Name: `<prefix> <preset name> <date>.<ext>`, parts joined by single spaces, empty parts dropped; clash appends ` 2`, ` 3`, ...
- Date formats (fixed list, no free-form): `2026-11-04 21.30.15` (`yyyy-MM-dd HH.mm.ss`, default), `20261104-213015` (`yyyyMMdd-HHmmss`), `04-11-2026 21.30` (`dd-MM-yyyy HH.mm`). `en_US_POSIX` locale, current time zone, date = take start.
- Shortcut Cmd+R; never fires while a text field is edited.
- The transport bar gains one button (Record, directly left of Play) plus a transient status item; no panel.
- User-facing strings say "Polytope"; code says GroovyBox. No emojis. Commit prefixes `feat:` / `test:` / `docs:`.
- New source files: run `xcodegen generate` and commit `GroovyBox.xcodeproj` in the same task. The entitlement change goes through `project.yml`.

## Rulings

Each is a decision the spec left to the builder.

- Ruling: the tap sits in `SequencerEngine.renderBlock`, right after `sequencerRender` returns, reading the output `AudioBufferList` — that buffer is the final master (soft clip and meters done) for the whole callback, chunking included, and `sequencerRender` keeps its signature — cost if wrong: none for sound; a later per-chunk tap would be a small move.
- Ruling: the ring is planar (two `float` arrays allocated in `gdsp_rec_create`), capacity `1 << 19` frames (11.9 s), indices are two `std::atomic<uint32_t>` frame counters wrapping naturally (2^19 divides 2^32) — cost if wrong: none, only the counters' difference matters, so a 13-hour-plus take is fine.
- Ruling: start / stop handshake: `requested` (0/1) is written only by the writer queue (plan review 1); the callback owns `capturing` and, on a 1 -> 0 transition or an overflow, bumps `stopAcks`. Ending a take with Record while playing waits on the writer queue for `stopAcks` to change (poll 2 ms, give up after 250 ms), then drains. Ending with Stop: the main actor stops the engine first (synchronous, so no callback runs after), reads `gdsp_rec_write_counter` as the take's end, and queues the end with that limit: drain up to it, then discard the rest — cost if wrong: at most one block (about 10 ms) extra in a take ended with Record.
- Ruling (final review, replaces the ack wait above): every take end (Record, Stop, quit, a transport that failed to start) reads `gdsp_rec_write_counter` on the main actor at the press and the end op drains exactly up to it, keyed by take id; there is no ack wait. A take ending while a newer take is queued leaves the capture running, and the new take starts at its own press counter when the capture ran without a break (otherwise it starts fresh, a few ms after the press). `stopAcks` is no longer used by the controller; it stays in the C API for the tap tests — cost if wrong: none.
- Ruling: a full ring makes `capture` write nothing for that block, set `overflowed`, stop capturing and bump `stopAcks`; the writer sees `overflowed`, ends the take and keeps what it wrote — the spec's "stop cleanly rather than glitch" — cost if wrong: the take ends early on a stalled disk, which is the spec's intent.
- Ruling: master volume reaches the recorder through `gdsp_rec_set_gain` (a `std::atomic<uint32_t>` holding the float's bits), set in `masterVolume.didSet` and in `SequencerEngine.init`; the observed `masterVolume` is never read by the callback — cost if wrong: the take steps volume per block where the mixer may smooth; inaudible at slider rates.
- Ruling (plan review 2): the writer is a plain 24-bit PCM writer, not `AVAudioFile` (this overrides the design's Builder-check line, because AVAudioFile only writes the header sizes on close, so a crash would lose the take's length). `TakeFileWriter` writes the header, packs int24 into a pre-allocated byte buffer and appends with `FileHandle.write(contentsOf:)`; after every drain that wrote frames, at most once a second (and always on the first drain and at `finish()`), it patches the sizes with `pwrite` on the file descriptor: WAV RIFF size (offset 4, LE, `36 + dataBytes`) and data size (offset 40, LE); AIFF FORM size (offset 4, BE, `46 + dataBytes`), COMM numSampleFrames (offset 22, BE) and SSND size (offset 42, BE, `8 + dataBytes`). An app crash keeps everything up to the last patch readable (the page cache survives a process crash; no `fsync`) — cost if wrong: at most one second of a crashed take is outside the header's length, still on disk.
- Ruling (plan review 2): a take stops cleanly at the 32-bit size limit (no RF64): `maxDataBytes = UInt32.max - 54` rounded down to whole 6-byte frames (about 4 h 30 min), for WAV and AIFF alike (both headers are 32-bit); `append` writes up to the limit and throws `TakeFileWriter.Failure.sizeLimitReached`; the controller ends the take with the notice "Recording stopped at the 4 GB file limit. Saved <name>" — cost if wrong: a very long jam splits by hand.
- Ruling (final review, replaces the WAV layout and the limit above): the WAV header is 68 bytes, WAVE_FORMAT_EXTENSIBLE (fmt 40 bytes, 24 valid bits, channel mask 0x3, PCM subformat GUID); the size patches are the RIFF size at offset 4 (LE, `60 + dataBytes`) and the data size at offset 64 (LE); AIFF is unchanged. `maxDataBytes = UInt32.max - 68` rounded down to whole 6-byte frames, so both 32-bit size fields fit — cost if wrong: none.
- Ruling: samples are quantised exactly as `AudioExporter` does (`Int32(max(-1, min(1, x)) * 8388607)`, truncation), through one shared `static func int24(_ x: Float) -> Int32` on `TakeFileWriter` that `AudioExporter` also calls, so "sample for sample at 24-bit" is an exact integer comparison: every read-back sample times 8 388 608, rounded, equals `int24(output * volume)` — cost if wrong: none; an extra or missing block or a wrong gain fails at once.
- Ruling: `LiveRecorder` is `@MainActor @Observable`, created once in `GroovyBoxApp.init` beside the engine and passed to `ContentView` and `FileCommands`; the transport is reached through a `RecordingTransport` protocol that `SequencerEngine` adopts, so tests drive a fake — cost if wrong: one more init parameter in two views.
- Ruling: the Play / Stop button calls `recorder.playToggle()` instead of `engine.togglePlayback()`, so Stop ends the take; `engine.stop()` alone never ends a take — cost if wrong: none, there are no other user stop paths.
- Ruling: New Pattern / Init stops the transport today; while recording it now restarts playback after the reset (`SequencerEngine.resumesAfterReset`), so the take continues as the spec asks; not recording, behaviour is unchanged — cost if wrong (plan review 5): the take has a hard splice at the reset (the old pattern's tails cut, the new one starts from silence), which may click; this is on the hand-check list.
- Ruling (plan review 4): `start()` / `stop()` reach the device through an injectable seam, `protocol AudioOutput: AnyObject { var volume: Float { get set }; func start(render: @escaping (UnsafeMutablePointer<AudioBufferList>, Int) -> Void) throws; func stop() }`, with `AVAudioEngineOutput` (today's AVAudioEngine + source node code, unchanged) in production and a `NullAudioOutput` in tests, set through `SequencerEngine.audioOutputForTesting`; tests then run the real `start`, `stop` and `newPattern` and drive `renderBlock` themselves — cost if wrong: one small protocol in the engine.
- Ruling: Cmd+R lives on a File-menu item ("Record" / "Stop Recording") in `FileCommands`, disabled while `!engine.isReady` or `ForwardingWatch.shared.isForwarding` (a text field is edited or a sheet / modal / panel is key); the toolbar button carries no shortcut (one item owns it, as Save as Preset) — Cmd shortcuts on toolbar buttons fire from text fields — cost if wrong: Cmd+R also blocked while a sheet is up, which is harmless.
- Ruling: Record button: `record.circle` idle; while recording `record.circle.fill` plus the elapsed time (`m:ss`, `h:mm:ss` from one hour) in `.mono(.body)`, tinted `theme.destructive`, redrawn by a `TimelineView(.periodic(from: .now, by: 0.25))`. The notice is a `RecordingStatusItem` immediately left of Record, shown only while `phase` is `.notice`: the message in `.mono(.caption)` secondary and a small bordered "Show in Finder" (as `ExportStatusItem`); a click on the message dismisses it — cost if wrong: layout tweak in the batch hand-check.
- Ruling: notice lifetimes: a plain "Saved ..." clears after 4 s (as export); fallback, overflow and error notices after 8 s.
- Ruling: elapsed time is the writer's drained frame count over 44 100 (lags by at most 50 ms) — cost if wrong: none.
- Ruling (plan review 1): take start and end run only on the serial writer queue, in order: `gdsp_rec_discard`, `gdsp_rec_clear_overflow` and `gdsp_rec_request(1)` for a new take run only after the previous take's `finish()`, and every `gdsp_rec_request` call (on or off) is made there. Picked over disabling Record until the previous outcome arrives, because the queue orders the takes by construction (no window to get wrong), Record stays responsive when a slow disk is still finishing the last take, and `phase` flips on the main actor at once. The new take's file name and `uniqueURL` are also resolved on the queue, after the previous file exists, so two quick takes never share a name — cost if wrong: a new take starts capturing a few ms after the press when the previous finish is slow.
- Ruling: a take of 0 frames (Record pressed twice at once, or the transport failed to start) deletes its file and shows "Nothing was recorded" — cost if wrong: none.
- Ruling: preset names are sanitised for file names: `/` and `:` become `-`, whitespace runs collapse to one space, leading dots and outer spaces are trimmed; a name that ends up empty is dropped — cost if wrong: an odd-looking name, never a failed write.
- Ruling: Settings is a new **Recording** tab (`record.circle`) in `PreferencesView`, after Export — the Export tab already fills its 420 pt height — sections Folder (path, Choose..., Reset to Default), Name (prefix, date format, Include preset name, live preview), Format (WAV / AIFF, footer "24-bit, 44.1 kHz stereo.") — cost if wrong: one tab to merge later.
- Ruling: Include preset name defaults to on — the preset is the most useful label on a jam — cost if wrong: a pref default.
- Ruling: folder resolution at take start: no bookmark -> default (created with intermediates); a bookmark that fails to resolve, resolves to a folder that does not exist, or resolves inside the Trash (`/.Trash/` path component) -> default and `fellBack = true`; a chosen folder is accessed with `startAccessingSecurityScopedResource` for the life of the take. A chosen folder that was deleted is not recreated — cost if wrong: one take in the default folder with a notice saying so.
- Ruling (plan review 6): a stale bookmark is refreshed on resolve: when `bookmarkDataIsStale` is set, `resolve` starts access, makes a new bookmark of the resolved URL and returns it in `Resolution.refreshedBookmark`; `Preferences.takeSettings` writes it back to `recordingFolderBookmark`. (`SessionPersistence` only has a TODO for this today; the recording folder implements it and leaves that TODO alone.) — cost if wrong: a moved folder's bookmark would eventually stop resolving and takes fall back to the default.
- Ruling: entitlements are declared in `project.yml` (`targets.GroovyBox.entitlements` with `path: GroovyBox.entitlements` and `properties:`), which xcodegen writes to the file: app-sandbox, `files.user-selected.read-write`, `assets.music.read-write` (new) and `files.bookmarks.app-scope` (new; app-scoped security bookmarks need it in the sandbox, for the export folder bookmark too) — cost if wrong: an unused entitlement in review.
- Ruling: the default folder is `FileManager.urls(for: .musicDirectory, in: .userDomainMask)[0]/Polytope/Recordings`; displayed and revealed with `resolvingSymlinksInPath()` (in the sandbox the container's `Music` is a symlink to `~/Music`) — cost if wrong: a container path in the Settings label.
- Ruling: quitting while recording finalises the take synchronously from the `willTerminate` observer (`finishForQuit`) — cost if wrong: at most the last second outside the header (plan review 2 patches the rest).
- Ruling (plan review 3): the GroovyDSP ABI goes from 10 to 11 (`gdsp_abi_version`, and the `GroovyDSPFoundationTests` ABI test) for the `gdsp_rec_*` functions — cost if wrong: none.

## Review Focus

1. Quitting the app mid-take: the take is finalised, not left with a broken header (Task 3 `finishForQuitWritesAValidTake`).
2. A preset name with `/`, `:` or only spaces: the file is still written, with a sanitised name (Task 2 `presetNameIsSanitised`).
3. A chosen folder moved to the Trash or deleted: the take goes to the default folder and the notice says so (Task 4 `trashedOrDeletedFolderFallsBack`).
4. Record off and on again at once, while the last take is still finishing: two separate files, neither losing nor sharing frames; and a take that never started leaves no empty file (Task 3 `rapidReRecordKeepsTakesApart`, `emptyTakeLeavesNoFile`).
5. The transport stopping and starting under a take (New Pattern / Init): playback resumes, the take continues across it, and only Stop / Record end it (Task 3 `newPatternWhileRecordingKeepsTheTake`, `transportRestartKeepsTheTake`).
6. A crash mid-take: the file opens with at least what was drained (Task 2 `unfinishedTakeIsReadable`).

---

### Task 1: The C++ recorder ring and the callback tap

**Files:**
- Create: `Sources/GroovyDSP/Recorder.h`, `Sources/GroovyDSP/Recorder.cpp`, `Sources/GroovyBox/Recording/RecordingTap.swift`
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (the `gdsp_rec_*` API), `Sources/GroovyDSP/GroovyDSP.cpp` (ABI 11), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`let recordingTap`, `renderBlock`, `masterVolume.didSet`, `init`), `Tests/GroovyBoxTests/GroovyDSPFoundationTests.swift` (ABI 11)
- Test: `Tests/GroovyBoxTests/RecordingTapTests.swift`, `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift` (new tests on `EngineRig`)
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Produces, C API (`GroovyDSP.h`; create / destroy unmarked, everything else `GDSP_NONBLOCKING`; one producer thread, one consumer thread, control calls from the consumer thread):
  ```c
  typedef struct GDSPRecorder GDSPRecorder;
  GDSPRecorder *gdsp_rec_create(int32_t capacityFrames);   // power of two; storage allocated here
  void gdsp_rec_destroy(GDSPRecorder *r);
  // producer (audio thread)
  void gdsp_rec_capture(GDSPRecorder *r, const float *left, const float *right, int32_t frames) GDSP_NONBLOCKING;
  // control
  void gdsp_rec_set_gain(GDSPRecorder *r, float gain) GDSP_NONBLOCKING;
  void gdsp_rec_request(GDSPRecorder *r, int32_t on) GDSP_NONBLOCKING;
  int32_t gdsp_rec_requested(const GDSPRecorder *r) GDSP_NONBLOCKING;
  int32_t gdsp_rec_stop_acks(const GDSPRecorder *r) GDSP_NONBLOCKING;
  int32_t gdsp_rec_overflowed(const GDSPRecorder *r) GDSP_NONBLOCKING;
  void gdsp_rec_clear_overflow(GDSPRecorder *r) GDSP_NONBLOCKING;
  // consumer
  int32_t gdsp_rec_capacity(const GDSPRecorder *r) GDSP_NONBLOCKING;
  int32_t gdsp_rec_available(const GDSPRecorder *r) GDSP_NONBLOCKING;
  uint32_t gdsp_rec_write_counter(const GDSPRecorder *r) GDSP_NONBLOCKING;
  uint32_t gdsp_rec_read_counter(const GDSPRecorder *r) GDSP_NONBLOCKING;
  int32_t gdsp_rec_read(GDSPRecorder *r, float *left, float *right, int32_t maxFrames) GDSP_NONBLOCKING;
  void gdsp_rec_discard(GDSPRecorder *r) GDSP_NONBLOCKING;     // read counter := write counter
  int64_t gdsp_rec_captured_frames(const GDSPRecorder *r) GDSP_NONBLOCKING; // frames accepted, tests
  ```
- Produces, Swift: `final class RecordingTap: @unchecked Sendable` — `static let defaultCapacityFrames: Int32 = 1 << 19`; `init(capacityFrames: Int32 = defaultCapacityFrames)` / `deinit` (create / destroy); `let handle: OpaquePointer`; `func capture(_ buffer: UnsafeMutablePointer<AudioBufferList>, frameCount: Int)` (glue: two-buffer guard, then `gdsp_rec_capture`); thin forwarding members `setGain(_:)`, `request(_ on: Bool)`, `isRequested`, `stopAcks`, `overflowed`, `clearOverflow()`, `capacity`, `available`, `writeCounter`, `readCounter`, `read(intoLeft:right:maxFrames:) -> Int`, `discard()`, `capturedFrames: Int64`.
- Produces: `SequencerEngine.recordingTap: RecordingTap` (`@ObservationIgnored let`).

- [ ] **Step 1: Write the failing tests** in `RecordingTapTests.swift` (through the Swift wrapper):
  - `ringRoundTripsAcrossTheWrap`: capacity 1024, requested, gain 1; capture 700 frames of ramp `i` (L) / `-i` (R), read 700, capture 700 more (wraps), read back -> every sample equals its ramp value.
  - `captureAppliesGain`: gain 0.5 -> read values are exactly `0.5 * input`.
  - `capturesOnlyWhileRequested`: capacity 4096, a 256-frame buffer of 0.25; not requested -> `available == 0`; `request(true)`, `setGain(0.5)`, capture -> 256 frames of 0.125; `request(false)`, capture -> still 256, `stopAcks == 1`.
  - `overflowStopsCapturing`: capacity 1024, requested; 4 x 256 fit; the 5th -> `overflowed`, `available == 1024`, `stopAcks == 1`; a 6th adds nothing; after `clearOverflow()` and draining, capture works again.
  - `readStopsAtALimit`: capture 1000, `read(maxFrames: 300)` returns 300 and `readCounter` advanced by 300; `discard()` -> `available == 0`.
  - `captureLeavesTheOutputUntouched`: the output buffer is bit-identical before and after `capture` (gain 0.5).
  - In `GroovyDSPFoundationTests`, the ABI test expects 11.

- [ ] **Step 2: Run** `swift test --filter RecordingTapTests` — FAIL (symbols not defined).

- [ ] **Step 3: Implement `Recorder.h/.cpp`** (namespace `gdsp`, `struct Recorder` behind the opaque type): `std::atomic<uint32_t>` write / read counters, `requested`, `overflowed`, `stopAcks`, `gainBits`; `float *left, *right` allocated in create; `bool capturing` and `int64_t captured` owned by the producer. Capture (all or nothing per block; two segments with a plain multiply loop, no FMA by the target's flags):

  ```
  want = requested.load(acquire) == 1
  if !capturing { if !want || overflowed.load(acquire) { return }; capturing = true }
  if !want { capturing = false; stopAcks.store(stopAcks.load(relaxed) + 1, release); return }
  if capacity - (write - read.load(acquire)) < frames {
      overflowed.store(1, release); capturing = false; stopAcks.store(+1, release); return }
  copy frames * gain at write & mask (wrap into two segments); captured += frames
  write.store(write + frames, release)
  ```
  The consumer `read` loads `write` (acquire), copies with `memcpy`, then stores `read` (release). Bump `gdsp_abi_version` to 11.

- [ ] **Step 4: Swift wrapper and engine wiring.** `RecordingTap` as above. `@ObservationIgnored let recordingTap = RecordingTap()`; in `init`, `recordingTap.setGain(masterVolume)`; `masterVolume.didSet` also calls `recordingTap.setGain(masterVolume)`; the last line of `renderBlock` (after the `renderedElapsed` store) is `recordingTap.capture(bufferList, frameCount: frameCount)`.

- [ ] **Step 5: Add the audio-thread tests** to `AudioThreadSafetyTests` (`EngineRig`, kick on step 0 and hats on every step via the existing helpers):
  - `recordingOnRenderBlockNoAlloc`: `rig.engine.recordingTap.request(true)`; 2 warm-up blocks of 256; then the malloc counter around 20 blocks of 256 and one of 5000 frames -> 0 allocations; `capturedFrames == 2*256 + 20*256 + 5000`.
  - `recordingOverflowNoAlloc`: a standalone `RecordingTap(capacityFrames: 1024)`, requested; after each `rig.render(frames: 512)`, `tap.capture(rig.abl, frameCount: 512)` inside the malloc counter, through the overflow (4 captures) -> 0 allocations and `tap.overflowed`.
  - `recordingDoesNotChangeTheOutput`: two `EngineRig`s with the same pattern, one recording; 40 blocks of 256 -> outputs bit-identical, and audible (peak > 0.01).

- [ ] **Step 6: Run** `swift test --filter RecordingTapTests`, `swift test --filter AudioThreadSafetyTests`, `swift test --filter GroovyDSPFoundationTests` — PASS; `swift build` shows no `-Wfunction-effects` warnings.

- [ ] **Step 7: Regenerate and commit.** `xcodegen generate`; `git add Sources/GroovyDSP Sources/GroovyBox/Recording Sources/GroovyBox/Sequencer/SequencerEngine.swift Tests/GroovyBoxTests GroovyBox.xcodeproj`; `git commit -m "feat: lock-free C++ recording ring and master-output tap"`.

---

### Task 2: The take writer and naming

**Files:**
- Create: `Sources/GroovyBox/Recording/TakeFileWriter.swift`, `Sources/GroovyBox/Recording/TakeNaming.swift`
- Modify: `Sources/GroovyBox/Export/AudioExporter.swift` (24-bit path calls `TakeFileWriter.int24`; 16-bit unchanged)
- Test: `Tests/GroovyBoxTests/TakeWriterTests.swift`
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Produces:
  - `enum RecordingFileFormat: String, CaseIterable, Sendable { case wav, aiff }` with `var fileExtension: String` (`"wav"`, `"aiff"`) and `var title: String` (`"WAV"`, `"AIFF"`).
  - `enum RecordingDateFormat: String, CaseIterable, Sendable { case dashed, compact, dayFirst }` with `var pattern: String` (`"yyyy-MM-dd HH.mm.ss"`, `"yyyyMMdd-HHmmss"`, `"dd-MM-yyyy HH.mm"`) and `func string(from: Date) -> String` (en_US_POSIX, current time zone).
  - `protocol TakeSink: AnyObject { func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int) throws; func syncHeader() throws; func finish() throws }`
  - `final class TakeFileWriter: TakeSink` — `init(url: URL, format: RecordingFileFormat, maxDataBytes: UInt64 = TakeFileWriter.defaultMaxDataBytes) throws` (creates the file and writes the header with zero sizes); `static let defaultMaxDataBytes: UInt64` (`(UInt64(UInt32.max) - 54) / 6 * 6`); `static let maxChunkFrames = 8192` (pre-allocated pack buffer of `8192 * 6` bytes; `append` splits larger requests); `static func int24(_ x: Float) -> Int32`; `enum Failure: Error, Equatable { case sizeLimitReached }`; `private(set) var framesWritten: Int`. `syncHeader()` patches the sizes now (the controller throttles it); `finish()` patches, closes, and is idempotent.
  - Header layouts: WAV 44 bytes (`RIFF`, size, `WAVE`, `fmt ` 16, PCM 1, 2 ch, 44 100, byte rate 264 600, block align 6, 24 bits, `data`, size; LE samples). AIFF 54 bytes (`FORM`, size, `AIFF`, `COMM` 18, 2 ch, numSampleFrames, 24 bits, 44 100 as 80-bit extended `40 0E AC 44 00 00 00 00 00 00`, `SSND`, size, offset 0, block size 0; BE samples).
  - `enum TakeNaming` — `static func sanitised(_ part: String) -> String`; `static func baseName(prefix: String, presetName: String?, includePreset: Bool, date: Date, format: RecordingDateFormat) -> String`; `static func uniqueURL(folder: URL, baseName: String, fileExtension: String, fileManager: FileManager = .default) -> URL`.

- [ ] **Step 1: Write the failing tests** (`TakeWriterTests.swift`; a temp folder per test, removed at the end):
  - `writesValidWAVAndAIFF` (arguments `[.wav, .aiff]`): a 1 kHz sine at 0.5, 10 000 frames in appends of 3000, 3000, 4000; `finish()`; `AVAudioFile(forReading:)` -> `length == 10_000`, `fileFormat.sampleRate == 44_100`, `channelCount == 2`, `mBitsPerChannel == 24`; bytes 0..<4 / 8..<12 are `RIFF` / `WAVE` or `FORM` / `AIFF`; every read-back sample `Int32((v * 8_388_608).rounded()) == TakeFileWriter.int24(input)`.
  - `appendLargerThanTheChunk`: one append of 20 000 frames -> `length == 20_000`.
  - `unfinishedTakeIsReadable` (arguments `[.wav, .aiff]`): append 10 000 frames, `syncHeader()`, append 3000 more without a sync, never call `finish()` (keep the writer alive) -> `AVAudioFile(forReading:)` opens and `length >= 10_000`.
  - `stopsAtTheSizeLimit`: `maxDataBytes: 6 * 1000`; append 600 -> ok; append 600 -> throws `.sizeLimitReached`; `framesWritten == 1000`; after `finish()` the file reads back 1000 frames.
  - `exportQuantisationUnchanged`: `AudioExporter` 24-bit export of a fixed buffer is byte-identical to before the refactor (hash a short WAV written before and after; record the hash in the test).
  - `baseNameFollowsTheSettings`: date 2026-11-04 21:30:15 from `Calendar.current`; `("Polytope", "Night Drive", true, .dashed)` -> `"Polytope Night Drive 2026-11-04 21.30.15"`; include off -> `"Polytope 2026-11-04 21.30.15"`; preset nil -> same; `.compact` -> `"Polytope Night Drive 20261104-213015"`; `.dayFirst` -> `"Polytope Night Drive 04-11-2026 21.30"`; prefix `""` -> `"Night Drive 2026-11-04 21.30.15"`.
  - `presetNameIsSanitised`: `"A/B: test"` -> `"A-B- test"`; `"  .hidden  name "` -> `"hidden name"`; `"   "` -> part dropped.
  - `clashAppendsANumber`: `Take.wav` exists -> `Take 2.wav`; that too -> `Take 3.wav`; an existing `Take.aiff` does not clash with `.wav`.

- [ ] **Step 2: Run** `swift test --filter TakeWriterTests` — FAIL.

- [ ] **Step 3: Implement.** `FileHandle(forWritingTo:)` after `FileManager.createFile`; `pwrite(handle.fileDescriptor, ...)` for the size patches (big-endian for AIFF); thrown errors keep their `NSError` (the controller maps them, Task 3).

- [ ] **Step 4: Run** `swift test --filter TakeWriterTests` and `swift test --filter AudioExporter` — PASS.

- [ ] **Step 5: Regenerate and commit.** `xcodegen generate`; `git commit -m "feat: crash-safe 24-bit WAV/AIFF take writer and take names"` (sources, test, project).

---

### Task 3: The recorder controller

**Files:**
- Create: `Sources/GroovyBox/Recording/LiveRecorder.swift`, `Sources/GroovyBox/Sequencer/AudioOutput.swift` (`AudioOutput`, `AVAudioEngineOutput`, `NullAudioOutput`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`start` / `stop` / `masterVolume` through `AudioOutput`; `audioOutputForTesting`; `newPattern` resume; `resumesAfterReset`; `extension SequencerEngine: RecordingTransport`), `Sources/GroovyBox/GroovyBoxApp.swift` (create the recorder; `finishForQuit()` first in the `willTerminate` observer)
- Test: `Tests/GroovyBoxTests/LiveRecorderTests.swift`
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: `RecordingTap` (Task 1); `TakeSink`, `TakeFileWriter`, `TakeNaming`, `RecordingFileFormat`, `RecordingDateFormat` (Task 2).
- Produces:
  - `protocol AudioOutput: AnyObject` as in the plan review 4 ruling; `SequencerEngine.audioOutputForTesting: AudioOutput` (DEBUG setter); `static func resumesAfterReset(wasPlaying: Bool, recordingRequested: Bool) -> Bool`.
  - `@MainActor protocol RecordingTransport: AnyObject { var isPlaying: Bool { get }; func start(); func stop() }`
  - `struct TakeSettings: Equatable, Sendable { var folder: URL; var fellBack: Bool; var isSecurityScoped: Bool; var prefix: String; var includePreset: Bool; var dateFormat: RecordingDateFormat; var format: RecordingFileFormat }` — from the init's `settings` closure (Task 4 builds it from `Preferences`).
  - `struct TakeOutcome: Equatable, Sendable { enum End: Equatable, Sendable { case user, writerFellBehind, sizeLimit, writeFailed(String), quit }; var url: URL?; var frames: Int; var end: End; var fellBack: Bool }`
  - `@MainActor @Observable final class LiveRecorder` —
    - `init(tap: RecordingTap, transport: RecordingTransport, presetName: @escaping @MainActor () -> String?, settings: @escaping @MainActor () -> TakeSettings, makeSink: @escaping @Sendable (URL, RecordingFileFormat) throws -> TakeSink = { try TakeFileWriter(url: $0, format: $1) }, now: @escaping () -> Date = Date.init, drainInterval: DispatchTimeInterval = .milliseconds(50), headerSyncInterval: TimeInterval = 1)`
    - `enum Phase: Equatable { case idle, recording, notice(TakeNotice) }`, `struct TakeNotice: Equatable { let message: String; let fileURL: URL? }`, `private(set) var phase: Phase`, `var isRecording: Bool`
    - `func toggleRecord()`, `func playToggle()`, `func finishForQuit()`, `func revealInFinder()`, `func dismissNotice()`
    - `var elapsedSeconds: Double` (non-observed; read in a `TimelineView`), `static func elapsedText(_ seconds: Double) -> String`
    - tests: `func waitForWriter()` (`writerQueue.sync {}`), `private(set) var outcomes: [TakeOutcome]` (appended on the writer queue under the stats lock, read after `waitForWriter`)
    - notice copy (exact): `"Saved \(fileName)"`; fallback `"Saved \(fileName) in Recordings (folder not found)"`; overflow `"Recording stopped: the disk could not keep up. Saved \(fileName)"`; size limit `"Recording stopped at the 4 GB file limit. Saved \(fileName)"`; write error mid-take `"Recording stopped: \(reason) Saved \(fileName)"`; error at start `"Could not record: \(reason)"` (no file); zero frames `"Nothing was recorded"`. `reason` is `AudioExporter.reason(for:fallback:)` of the POSIX code (an `NSCocoaErrorDomain` error uses its `NSUnderlyingErrorKey` POSIX code; `NSFileWriteOutOfSpaceError` maps to "The disk is full.").

Semantics (spec Goals 2-5 and the rulings above; every tap control call runs on the writer queue):
- `toggleRecord()` while not recording: `phase = .recording` at once; capture `settings()`, `presetName()` and `now()` on the main actor; queue a start op: name and `uniqueURL`, scope, `makeSink` (a throw -> post "Could not record: ..." and `phase = .idle`), `discard()`, `clearOverflow()`, `request(true)`, start the drain timer. Then on the main actor `if !transport.isPlaying { transport.start() }`; if still not playing, end the take as `.user` (0 frames -> deleted).
- `toggleRecord()` while recording: `phase` leaves `.recording` at once; queue an end op: `request(false)`, wait for `stopAcks` to change (2 ms polls, 250 ms cap) when the transport was playing at the press, drain all, `finish()`, post the outcome.
- `playToggle()`: playing and recording -> `transport.stop()`, read `tap.writeCounter` as `endAt`, queue an end op with that limit (no ack wait; drain up to `endAt`, `request(false)`, `discard()`); playing, not recording -> `transport.stop()`; stopped -> `transport.start()`.
- The drain timer (on the queue) reads up to 8192 frames per `read` into two pre-allocated arrays, appends, adds to the frame count (an `OSAllocatedUnfairLock` read by `elapsedSeconds`), and calls `syncHeader()` on the first drain and then when `headerSyncInterval` has passed; on `tap.overflowed` it drains the rest and ends as `.writerFellBehind`; `.sizeLimitReached` ends as `.sizeLimit`; any other throw ends as `.writeFailed(reason)`. All of them `request(false)` on the queue.
- A finished take with 0 frames removes its file. A chosen folder's security scope (Task 4) is released after `finish()`.
- `finishForQuit()`: if recording, `writerQueue.sync` an end op (ack wait, drain, `finish()`).
- The notice auto-clears after 4 s (plain) or 8 s (others) unless a new take started; `revealInFinder()` calls `NSWorkspace.shared.activateFileViewerSelecting([url.resolvingSymlinksInPath()])` and dismisses.
- `SequencerEngine.newPattern`: `let resume = Self.resumesAfterReset(wasPlaying: isPlaying, recordingRequested: recordingTap.isRequested)` before the stop; `if resume { start() }` as the last line.

- [ ] **Step 1: Write the failing tests** (`@MainActor`; a `FakeTransport: RecordingTransport` whose `start` / `stop` flip `isPlaying` and count calls, with a `startFails` flag; a temp folder through `settings`; `drainInterval: .milliseconds(5)`; "capture" below means `tap.capture` on a synthetic 512-frame buffer, the test thread playing the audio thread):
  - `takeEqualsTheLiveRender` (arguments volume `[1.0, 0.5]`): an `EngineRig` (make it internal if needed; kick on 0, 4, 8, 12, hats on every step), `engine.masterVolume = volume`, a recorder on `engine.recordingTap` with a playing `FakeTransport`; `toggleRecord()`; `waitForWriter()` (the start op has requested); render 200 blocks of 256, keeping each output block; `toggleRecord()`; one more `rig.render(frames: 256)` (the ack); `waitForWriter()`; read back -> `length == 200 * 256`, every sample `Int32((v * 8_388_608).rounded()) == TakeFileWriter.int24(output * Float(volume))`, and the output peak > 0.01.
  - `recordWhileStoppedStartsPlayback`: stopped -> `toggleRecord()` -> `startCount == 1`, `isRecording`.
  - `recordAgainKeepsPlaying`: playing, recording -> `toggleRecord()` -> `stopCount == 0`, not recording, `outcomes.last?.end == .user`.
  - `stopEndsBoth`: playing, recording, 4 captures -> `playToggle()` -> `stopCount == 1`; one capture after the stop (a quick Play) -> the take has exactly the 4 blocks.
  - `rapidReRecordKeepsTakesApart`: a sink factory whose `append` sleeps 20 ms per call; take 1: `toggleRecord()`, `waitForWriter()`, 10 captures of constant 0.25, `toggleRecord()`, one capture of 0.25 (the ack); immediately `toggleRecord()` again (take 1 still finishing); `waitForWriter()`; take 2: 10 captures of 0.5, `toggleRecord()`, one capture (ack), `waitForWriter()` -> two files with different names; file 1 is exactly 10 blocks, all samples `int24(0.25)`; file 2 exactly 10 blocks, all `int24(0.5)`; `outcomes.count == 2`.
  - `transportRestartKeepsTheTake`: recording; 10 captures; `transport.stop()`; `transport.start()` (direct); 10 captures; `toggleRecord()` + ack -> one file of 20 blocks.
  - `newPatternWhileRecordingKeepsTheTake`: `SequencerEngine` with `audioOutputForTesting = NullAudioOutput()`, setups published as in `EngineRig`, `isReady = true`, `start()`, a `LiveRecorder` on it as transport; `toggleRecord()`, `waitForWriter()`; render 4 blocks; `engine.newPattern(preferences: Preferences.makeForTesting(suiteName:))` -> `engine.isPlaying`, `engine.recordingTap.isRequested`; `capturedFrames` before and after one more `renderBlock` of 256 differ by 256; also `resumesAfterReset` truth table `(true, true) -> true`, `(true, false) -> false`, `(false, true) -> false`, and with no take `newPattern` leaves the transport stopped.
  - `slowWriterStopsTheTakeCleanly`: `RecordingTap(capacityFrames: 4096)`; a `BlockingSink` whose `append` increments `entered`, waits on a semaphore, then increments `returned`; record, `waitForWriter()`; 20 captures, counting each return in `capturesReturned`; then, before signalling: `capturesReturned == 20`, `sink.entered >= 1`, `sink.returned == 0` (every capture returned while the writer was blocked), and `tap.overflowed`; signal the semaphore (enough permits); `waitForWriter()`, then let the main actor run -> `outcomes.last?.end == .writerFellBehind`, `frames == tap.capturedFrames`, notice starts with `"Recording stopped: the disk could not keep up."`.
  - `writeErrorStopsTheTake`: a sink whose second `append` throws `NSError(domain: NSPOSIXErrorDomain, code: 28)` -> `.writeFailed("The disk is full.")`, `tap.isRequested == false`.
  - `sizeLimitEndsTheTake`: a sink that throws `.sizeLimitReached` -> `.sizeLimit` and the 4 GB notice.
  - `emptyTakeLeavesNoFile`: `startFails` transport -> `toggleRecord()`, `waitForWriter()` -> not recording, folder empty, notice `"Nothing was recorded"`.
  - `finishForQuitWritesAValidTake`: record, 10 captures, `finishForQuit()` -> the file opens with `length == 10 * 512`.
  - `drainsSyncTheHeader`: real `TakeFileWriter`, record, 10 captures, wait until `elapsedSeconds > 0` (the first drain) -> with the take still open, `AVAudioFile(forReading:)` sees `length > 0`.
  - `noticeNamesTheFile`: a `.user` take named `Polytope 2026-11-04 21.30.15.wav` -> `phase == .notice(.init(message: "Saved Polytope 2026-11-04 21.30.15.wav", fileURL: url))`.
  - `elapsedText`: 0 -> `"0:00"`, 61.9 -> `"1:01"`, 3725 -> `"1:02:05"`.

- [ ] **Step 2: Run** `swift test --filter LiveRecorderTests` — FAIL.

- [ ] **Step 3: Implement `AudioOutput`** (move the AVAudioEngine + source node code out of `start` / `stop` unchanged; `masterVolume.didSet` sets `audioOutput.volume`) and **`LiveRecorder`** per the semantics above; the writer state (sink, buffers, counters, timer, current take) lives in a private `final class TakeSession: @unchecked Sendable` confined to the serial queue `com.tonefreak.groovybox.recording` (QoS `.userInitiated`).

- [ ] **Step 4: Wire the app.** `extension SequencerEngine: RecordingTransport {}`. In `GroovyBoxApp.init`, build `LiveRecorder(tap: engine.recordingTap, transport: engine, presetName: { engine.patternView.presetName }, settings: ...)` into `@State private var recorder`; until Task 4 the settings closure returns the default folder, `"Polytope"`, include on, `.dashed`, `.wav`. Call `recorder.finishForQuit()` first in the `willTerminate` observer.

- [ ] **Step 5: Run** `swift test --filter LiveRecorderTests`, `swift test --filter AudioThreadSafetyTests`, then `swift test` — PASS.

- [ ] **Step 6: Regenerate and commit.** `xcodegen generate`; `git commit -m "feat: live recorder controller with streamed takes"` (sources, test, project).

---

### Task 4: Settings and the folder

**Files:**
- Create: `Sources/GroovyBox/Recording/RecordingFolder.swift`
- Modify: `Sources/GroovyBox/Models/Preferences.swift`, `Sources/GroovyBox/Views/PreferencesView.swift` (Recording tab), `Sources/GroovyBox/Recording/LiveRecorder.swift` (`TakeSettings` from `Preferences`, security scope), `Sources/GroovyBox/GroovyBoxApp.swift`, `project.yml`, `GroovyBox.entitlements` (written by xcodegen)
- Test: `Tests/GroovyBoxTests/RecordingPreferencesTests.swift`
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: `TakeSettings`, `RecordingFileFormat`, `RecordingDateFormat`, `TakeNaming` (Tasks 2-3).
- Produces:
  - `Preferences`: keys `recordingFolderBookmark`, `recordingNamePrefix`, `recordingDateFormat`, `recordingIncludesPresetName`, `recordingFormat` under the existing prefix; properties `recordingFolderBookmark: Data?` (nil), `recordingNamePrefix: String` ("Polytope"; a stored empty string stays empty), `recordingDateFormat: RecordingDateFormat` (`.dashed`), `recordingIncludesPresetName: Bool` (true, sentinel pattern as `tooltipsEnabled`), `recordingFormat: RecordingFileFormat` (`.wav`).
  - `enum RecordingFolder` — `static func defaultFolder(fileManager: FileManager = .default) -> URL`; `struct Resolution: Equatable { let url: URL; let fellBack: Bool; let isSecurityScoped: Bool; let refreshedBookmark: Data? }`; `static func resolve(bookmark: Data?, defaultFolder: URL, fileManager: FileManager = .default, resolver: (Data) throws -> (url: URL, isStale: Bool) = RecordingFolder.resolveBookmark) -> Resolution` (the resolver seam lets a test report a stale bookmark); `static func makeBookmark(for url: URL) throws -> Data` (`.withSecurityScope`); `static func displayPath(_ url: URL) -> String` (symlinks resolved, home abbreviated to `~`).
  - `extension Preferences { func takeSettings(defaultFolder: URL) -> TakeSettings }` (resolves the folder with `RecordingFolder.resolve` and writes a `refreshedBookmark` back to `recordingFolderBookmark`).

- [ ] **Step 1: Write the failing tests:**
  - `recordingSettingsPersist`: `Preferences.makeForTesting(suiteName:)`; fresh values equal the defaults above; set prefix `"Jam"`, `.compact`, include off, `.aiff`, a bookmark; a second instance via `makeForTesting(seededDefaults:)` on the same suite reads them back.
  - `emptyPrefixSurvives`: prefix `""` persists as `""`.
  - `noBookmarkUsesTheDefault`: `resolve(bookmark: nil, defaultFolder: tmp/Recordings)` -> that URL, `fellBack == false`, and the folder now exists.
  - `chosenFolderResolves`: bookmark a temp folder -> its URL, `fellBack == false`, `isSecurityScoped == true`.
  - `trashedOrDeletedFolderFallsBack`: bookmark a temp folder, delete it -> default, `fellBack == true`; a bookmark of a folder inside a directory named `.Trash` -> default, `fellBack == true`; garbage `Data([1,2,3])` -> default, `fellBack == true`.
  - `staleBookmarkIsRefreshed`: a resolver returning `(tempFolder, isStale: true)` -> `refreshedBookmark != nil` and it resolves to the same folder; through `Preferences.takeSettings`, `recordingFolderBookmark` now equals that refreshed data; with `isStale: false`, `refreshedBookmark == nil` and the preference is untouched.
  - `fallbackTakeSaysSo` (recorder with settings built from a `Preferences` whose bookmark points at a deleted folder): notice `"Saved <name> in Recordings (folder not found)"` and the file is in the default folder.

- [ ] **Step 2: Run** `swift test --filter RecordingPreferencesTests` — FAIL.

- [ ] **Step 3: Implement** `RecordingFolder`, the `Preferences` fields (init reads and defaults like the existing ones), and the recorder's take start: `startAccessingSecurityScopedResource()` on a scoped folder before `makeSink`, `stopAccessing...` after `finish()`; the `GroovyBoxApp` settings closure now reads `Preferences.shared` with `RecordingFolder.defaultFolder()`.

- [ ] **Step 4: Recording tab.** `private struct RecordingPreferences: View` as the sixth tab (tag 5, Accessibility becomes 6), `Label("Recording", systemImage: "record.circle")`, `Form` `.formStyle(.grouped)`, matching `ExportPreferences`:
  - Section "Folder": `RecordingFolder.displayPath` of the resolved folder (secondary, one line, middle truncation), `Button("Choose...")` (NSOpenPanel as `pickDefaultFolder`, title "Choose Recordings Folder"), `Button("Reset to Default")` (sets the bookmark to nil; disabled when nil). Footer: "Takes are saved here automatically. If the folder is missing, they go to ~/Music/Polytope/Recordings."
  - Section "Name": `TextField("Prefix", text:)`, `Picker("Date format")` listing each format's `string(from: Date())`, `Toggle("Include the preset name")`, and a preview row `LabeledContent("Next take") { Text(preview) }` where preview is `baseName(...) + "." + ext` for `now` and the loaded preset name (pass `engine.patternView.presetName` into `PreferencesView` as an optional `presetName: String?`, nil-safe).
  - Section "Format": `Picker("Format")` WAV / AIFF; footer "24-bit, 44.1 kHz stereo."
  - Every control has `.tooltip`.

- [ ] **Step 5: Entitlements via project.yml.** Under `targets.GroovyBox` add:
  ```yaml
  entitlements:
    path: GroovyBox.entitlements
    properties:
      com.apple.security.app-sandbox: true
      com.apple.security.files.user-selected.read-write: true
      com.apple.security.files.bookmarks.app-scope: true
      com.apple.security.assets.music.read-write: true
  ```
  Run `xcodegen generate`; check `GroovyBox.entitlements` now has the four keys and `CODE_SIGN_ENTITLEMENTS = GroovyBox.entitlements` is still in the pbxproj (drop the duplicate explicit setting only if xcodegen sets it).

- [ ] **Step 6: Run** `swift test --filter RecordingPreferencesTests`, then `swift build` and `swift test` — PASS.

- [ ] **Step 7: Commit.** `git commit -m "feat: Recording settings, folder bookmark and Music entitlement"` (sources, tests, `project.yml`, `GroovyBox.entitlements`, project).

---

### Task 5: The transport UI

**Files:**
- Create: `Sources/GroovyBox/Views/RecordButton.swift` (`RecordButton`, `RecordingStatusItem`)
- Modify: `Sources/GroovyBox/Views/TransportToolbar.swift`, `Sources/GroovyBox/ContentView.swift`, `Sources/GroovyBox/Views/FileCommands.swift`, `Sources/GroovyBox/GroovyBoxApp.swift`
- Test: `Tests/GroovyBoxTests/RecordCommandTests.swift`
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: `LiveRecorder` (`phase`, `isRecording`, `elapsedSeconds`, `elapsedText`, `toggleRecord`, `playToggle`, `revealInFinder`, `dismissNotice`).
- Produces: `FileCommands.recordEnabled(isReady: Bool, isForwarding: Bool) -> Bool` (`isReady && !isForwarding`); `FileCommands.recordTitle(isRecording: Bool) -> String` (`"Record"` / `"Stop Recording"`); `RecordButton.accessibilityLabel(isRecording: Bool, elapsed: Double) -> String` (`"Record"`; recording: `"Stop recording, " + LiveRecorder.elapsedText(elapsed)`).

- [ ] **Step 1: Write the failing tests:** `recordEnabled` truth table (`(true,false) -> true`, any other -> false); `recordTitle`; `RecordButton.accessibilityLabel(isRecording: false, elapsed: 0) == "Record"` and `(true, 61) == "Stop recording, 1:01"`.

- [ ] **Step 2: Run** `swift test --filter RecordCommandTests` — FAIL.

- [ ] **Step 3: Implement the views.** `TransportToolbar` gains `let recorder: LiveRecorder`; in the `.primaryAction` group, right before the Play button: `if case .notice = recorder.phase { RecordingStatusItem(recorder: recorder) }` then `RecordButton(recorder: recorder)`. `RecordButton`: as the Record button ruling; tooltip `"Record the master output (⌘R)"` / `"Stop recording (⌘R)"`; no `.keyboardShortcut`. `RecordingStatusItem`: as the notice ruling; button title "Show in Finder" (hidden when `fileURL` is nil). `ContentView` passes `recorder` and sets `onPlayToggle: { recorder.playToggle() }`; `ContentView(engine:recorder:)` from `GroovyBoxApp`.

- [ ] **Step 4: Cmd+R.** In `FileCommands` (now `init(engine:recorder:)`), after Save as Preset: `Button(Self.recordTitle(isRecording: recorder.isRecording)) { recorder.toggleRecord() }.keyboardShortcut("r", modifiers: .command).disabled(!Self.recordEnabled(isReady: engine.isReady, isForwarding: watch.isForwarding))`. Add a `Divider()` before it.

- [ ] **Step 5: Run** `swift test --filter RecordCommandTests`, `swift build`, `swift test` — PASS.

- [ ] **Step 6: Regenerate and commit.** `xcodegen generate`; `git commit -m "feat: Record button, elapsed time, saved notice and Cmd+R"`.

---

### Task 6: Docs and the gate

**Files:**
- Modify: `Sources/GroovyBox/Manual/Pages/ExportPage.swift`, `Sources/GroovyBox/Manual/Pages/PreferencesPage.swift`, `Sources/GroovyBox/Manual/Pages/KeyboardShortcutsPage.swift`, `Sources/GroovyBox/Manual/Pages/GettingStartedPage.swift` (toolbar list), `Sources/GroovyBox/Models/ReleaseNotes.swift` (current DRAFT entry), `Tests/GroovyBoxTests/ManualCompletenessTests.swift`, `docs/UI_GUIDELINES.md`, `docs/testing.md`, `README.md`, `TODO.md` (v0.9 line), `docs/plans/2026-11-04-live-recording-design.md` (status line), `CLAUDE.md` (audio pipeline paragraph: the tap), `docs/TESTFLIGHT.md` if it lists entitlements.

- [ ] **Step 1: Failing manual test.** `ManualCompletenessTests.exportChapterCoversRecording`: the `export` page's `plainText` contains `"Record"`, `"Cmd+R"`, `"Recordings"`, `"Show in Finder"`; the `preferences` page contains `"Recording"`, `"Prefix"`, `"Date format"`. Run — FAIL.

- [ ] **Step 2: Manual text** (user words, no developer terms — `part1HasNoDeveloperText`): ExportPage `## Recording a jam` (what is captured: the master output as heard, at master volume; Record while stopped / playing; Record again vs Stop; presets and New Pattern keep recording; where takes go and the name; the notice and Show in Finder; a slow disk stops the take and keeps it; reverb and delay tails after the end are not in the file). PreferencesPage `## Recording` (each setting). KeyboardShortcutsPage: `| Cmd+R | Record or stop recording (not while typing) |`. GettingStartedPage toolbar list: Record beside Play. Run the manual tests — PASS.

- [ ] **Step 3: Developer docs.** Release note in the DRAFT entry: "Live recording: press Record (Cmd+R) to record what you hear, knob moves and preset changes included. Takes save automatically to Music > Polytope > Recordings as 24-bit WAV or AIFF; choose the folder and the names in Settings > Recording." UI_GUIDELINES "Native toolbar for transport" (Record button, status item) and "Keyboard shortcut convention" (Cmd+R as a File-menu item gated on `isForwarding`); `docs/testing.md` (the four new suites and the recording tests in `AudioThreadSafetyTests`); README feature list; CLAUDE.md: the audio-pipeline paragraph says `renderBlock` ends with `recordingTap.capture` (glue into `gdsp_rec_capture`, a copy into the C++ ring, no I/O), and the GroovyDSP paragraph lists the recorder (`Recorder.cpp`, ABI 11); design status line "Implemented 2026-11-04; plan ...". Commit `docs: live recording in the manual, release notes and guides`.

- [ ] **Step 4: Gate.** Run the `groovy-verify` skill against the loop branch: build, full suite (note the count), `AudioThreadSafetyTests` alone, `xcodegen generate` + `git diff --exit-code GroovyBox.xcodeproj`, emoji scan, and the release bench (the callback and GroovyDSP changed): `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` — means no worse than the base (the tap is one copy loop per block while recording, a load and a branch otherwise). Report `VERIFY: GREEN (<n> tests)`.

- [ ] **Step 5: Batch hand-check list** (for the user, in the loop report, not code): record a jam with knob moves, a preset change and New Pattern -> one continuous take; listen at the New Pattern splice (a hard cut that may click); the button turns red with the time; Stop saves; the notice and Show in Finder; Cmd+R in the track-rename field and the Settings prefix field types nothing and does not record; the TestFlight build writes to `~/Music/Polytope/Recordings` without a prompt; a chosen folder survives a relaunch.

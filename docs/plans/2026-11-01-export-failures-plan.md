# Show a Failed Export -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** a failed export write (mix, stems or MIDI) is always reported in an "Export failed" alert, and the export sheet stays open.

**Architecture:** the writes move out of `ExportView` into a small testable `ExportWriter` (new file `Sources/GroovyBox/Export/ExportWriter.swift`) that returns an `ExportOutcome` (the failures plus how many files were attempted). `AudioExporter.write` maps common OSStatus codes to plain-word reasons and deletes a file it created but could not finish. `ExportView` calls the writer, closes on success, and shows an `.alert` with the outcome's message on failure.

**Tech Stack:** Swift 6, SwiftUI, AudioToolbox (`AudioFileCreateWithURL` / `AudioFileWriteBytes` / `AudioFileClose`), Swift Testing.

**Spec:** `docs/plans/2026-11-01-small-cleanups-design.md`, section "A. Show a failed export" and "Constraints (all three)". Sections C and D are not part of this plan.

## Global Constraints

- Audio thread untouched; `AudioThreadSafetyTests` stay green.
- No user-visible change except the "Export failed" alert (and the sheet staying open on a failure).
- No emojis anywhere. Commit prefix `fix:` for every commit of this item (first line under 70 chars).
- Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`), tests under `Tests/GroovyBoxTests/`.
- `docs/testing.md` gets a row for the new test suite. A release-note line goes into the current DRAFT entry of `Sources/GroovyBox/Models/ReleaseNotes.swift` (build 0.8.0 (3)), in `changed:`.
- A new source file means `xcodegen generate` and committing `GroovyBox.xcodeproj` in the same commit.
- File names in the alert are the last path component only, never the full path. Reasons are `localizedDescription`. Files that did write are kept (no rollback).

## Rulings

- Ruling: a new file `Export/ExportWriter.swift` holds `ExportFailure`, `ExportOutcome` and `ExportWriter` -- `AudioExporter.swift` stays the WAV / AIFF encoder and the view stays thin -- cost if wrong: one file to fold back, plus an `xcodegen generate`.
- Ruling: the OSStatus mapping lives in `AudioExporter` (`AudioExporter.reason(for:fallback:)`) and is applied to both the create and write errors, and also to a failed `AudioFileClose` -- a disk that fills while the header is finalised must not pass as success -- cost if wrong: a close failure that is harmless gets reported (unlikely; close only fails on I/O).
- Ruling: the table maps both Carbon File Manager codes and POSIX errno values (AudioToolbox returns either, depending on the path), see Task 1 Step 3. Anything else reads "Failed to create audio file (error N)." / "Failed to write audio data (error N)." with `N` the decimal OSStatus -- cost if wrong: a real-world code shows the generic text; the user still sees that it failed.
- Ruling: on a create failure, `AudioExporter.write` first checks whether `url.deletingLastPathComponent()` exists as a directory; if it does not, the reason is the missing-folder text, otherwise the status is mapped through the table -- on macOS 27 a missing folder and a directory at the target path both return 2003334207 (`kAudioFileUnspecifiedError`, 'wht?'), so the status alone cannot tell them apart -- cost if wrong: an extra `fileExists` call per failed create, nothing else.
- Ruling: 2003334207 stays out of the table (it falls through to "Failed to create audio file (error 2003334207)."); a 0o555 folder returns -54, already in the permission row -- cost if wrong: a directory-at-path failure shows the generic text with the code, which is still honest.
- Ruling: if a test reveals another unmapped code, add it to a row only when the code means that one thing, and name the observed code in the commit -- cost if wrong: none, the test fails until it is mapped.
- Ruling: the "existing path left alone" check is folded into `stemsPartialFailureKeepsWrittenFiles` (no separate test) -- Swift Testing runs tests in parallel, so no test may depend on another test's folder -- cost if wrong: none.
- Ruling: `stemsIntoReadOnlyFolder` is `.enabled(if: geteuid() != 0)` (root ignores 0o555) and keeps the `defer` that resets the folder to 0o755 before removing it -- cost if wrong: the case is skipped on a root CI runner.
- Ruling: `AudioExporter.write` deletes the file only when `AudioFileCreateWithURL` succeeded and a later step (write or close) failed. A create failure leaves the path alone, because whatever is there (a locked file) is not ours -- cost if wrong: a create that erased a file and then failed leaves an empty file behind (not seen in practice).
- Ruling: MIDI keeps the plain non-atomic `data.write(to:)` (an atomic write creates a sibling temp file, which the sandbox may refuse for a save-panel URL); on a throw, a file at the URL that did not exist before the write is deleted -- cost if wrong: an overwritten MIDI that failed halfway stays truncated (MIDI files are a few KB, so practically never).
- Ruling: the alert message is one line per failure, `"<fileName>: <reason>"`, in write order; for audio stems a final line `"<written> of <attempted> stems were written."` (also when 0 were written). Mix and MIDI (including MIDI "Stems", one file) have no count line -- cost if wrong: copy tweak.
- Ruling: the alert's only button is "OK" (role `.cancel`); dismissing it leaves the sheet open with every setting as it was -- cost if wrong: none.
- Ruling: TODO.md has no separate backlog line for the `try?` writes (checked: no line mentions it), so nothing in the backlog is ticked; the Loop queue line is ticked by the loop (`next-item`), not by this plan.
- Ruling: the existing silent early returns (no setup publisher; `render(.mix)` returning no buffer; a cancelled panel) are not writes and stay as they are.

## Review Focus

1. A read-only folder (permissions 0o555) for stems: every stem fails with the permission reason, the count line reads "0 of N stems were written.", and no file is left in the folder. Pinned by `stemsIntoReadOnlyFolder` (Task 1).
2. A partial stems export (some stems write, one fails): the written files stay, the message counts them correctly. Pinned by `stemsPartialFailureKeepsWrittenFiles` (Task 1), forcing one failure by pre-creating a directory at that stem's file path.
3. Overwriting an existing file that cannot be replaced (a directory at the target path / a read-only target): the failure is reported and the existing thing at the path is not deleted. Pinned inside `stemsPartialFailureKeepsWrittenFiles` (Task 1).
4. A failure after the file was created (write or close fails): the half-written file is removed. Not reproducible without filling a disk; pinned by code review of `AudioExporter.write` only (the deletion path is shared by write and close failures and must run after `AudioFileClose`).
5. The sheet after a failure: still open, alert dismissable, a second Export from the same sheet works and closes it. Manual check in the batch test (the alert is not UI-tested, per the spec).

---

### Task 1: Testable writer with readable reasons and partial-file deletion

**Files:**
- Modify: `Sources/GroovyBox/Export/AudioExporter.swift:41-116` (`write`)
- Create: `Sources/GroovyBox/Export/ExportWriter.swift`
- Create: `Tests/GroovyBoxTests/ExportWriterTests.swift`
- Modify: `docs/testing.md` (new row after the `AudioExporterTests` row, ~line 186)
- Modify: `GroovyBox.xcodeproj` (via `xcodegen generate`)

**Interfaces:**
- Produces (used by Task 2):

```swift
struct ExportFailure: Equatable, Sendable {
    let fileName: String   // last path component only
    let reason: String     // plain words, non-empty
}

struct ExportOutcome: Equatable, Sendable {
    var attempted: Int
    var failures: [ExportFailure]
    var isAudioStems: Bool
    var succeeded: Bool { get }        // failures.isEmpty
    var alertMessage: String { get }   // see Rulings
}

enum ExportWriter {
    static func writeMix(_ mix: StereoBuffer, to url: URL, format: AudioExportFormat) -> ExportOutcome
    static func writeStems(_ stems: [StereoBuffer], into folder: URL, format: AudioExportFormat) -> ExportOutcome
    static func writeMIDI(_ data: Data, to url: URL) -> ExportOutcome
}

extension AudioExporter {
    static func reason(for status: OSStatus, fallback: String) -> String
}
```

`writeStems` names each file `"\(stem.name).\(format.fileExtension)"` in `folder` (exactly as `ExportView.swift:260` does today) and keeps going after a failure. `writeMix` / `writeMIDI` have `attempted == 1`, `isAudioStems == false`.

- [ ] **Step 1: Write the failing tests** in `Tests/GroovyBoxTests/ExportWriterTests.swift`, `@Suite("Export Writer Tests") struct ExportWriterTests`. Buffers are hand-built (`StereoBuffer(left: [Float](repeating: 0.1, count: 4410), right: same, name: "kick")`, names `kick`, `snare`, `hihat`); MIDI data from `MIDIExporter.exportMix(pattern: SequencerPattern(), trackIndices: [0], steps: 16, repetitions: 1)`. Each test makes its own folder under `FileManager.default.temporaryDirectory` with a UUID, and removes it in `defer` (restoring 0o755 first where it changed permissions).

  - `writableFolderHasNoFailures`: mix to `tmp/export.wav` (`.wav16`), stems `[kick, snare, hihat]` into `tmp/` (`.aiff24`), MIDI to `tmp/export.mid`. Each outcome: `succeeded`, `failures.isEmpty`; files `export.wav`, `kick.aiff`, `snare.aiff`, `hihat.aiff`, `export.mid` exist with size > 0; stems outcome `attempted == 3`.
  - `missingFolderFailsEveryFile`: the three writes (all audio as `.wav16`) with `tmp/does-not-exist/` as the folder. Mix: `failures == [ExportFailure(fileName: "export.wav", reason: <missing-folder text>)]`. Stems: 3 failures, file names `kick.wav`, `snare.wav`, `hihat.wav` in order, each reason the missing-folder text; `alertMessage` ends with `"0 of 3 stems were written."`. MIDI: one failure, `fileName == "export.mid"`, `!reason.isEmpty` (the system's own text, not asserted further).
  - `stemsIntoReadOnlyFolder` (`@Test(.enabled(if: geteuid() != 0))`, `defer` resets the folder to 0o755 before removing it): folder set to `posixPermissions: 0o555`; stems fail 3 times with the permission text, `alertMessage` ends with `"0 of 3 stems were written."`, `contentsOfDirectory(folder)` is empty. Mix to `folder/export.wav` fails with the permission text. MIDI to `folder/export.mid` fails with a non-empty reason.
  - `stemsPartialFailureKeepsWrittenFiles`: create a directory named `snare.wav` inside the folder first; write `[kick, snare, hihat]` as `.wav16`. `failures.count == 1`, `failures[0].fileName == "snare.wav"`, non-empty reason, and `failures[0].reason != AudioExporter.missingFolderReason` (the folder exists); `kick.wav` and `hihat.wav` exist; `alertMessage == "snare.wav: <reason>\n2 of 3 stems were written."`; the `snare.wav` directory still exists after the failed write (`fileExists(atPath:isDirectory:)` true with `isDirectory` true).
  - `alertMessageForMixHasNoCountLine`: `ExportOutcome(attempted: 1, failures: [ExportFailure(fileName: "export.wav", reason: "The disk is full.")], isAudioStems: false).alertMessage == "export.wav: The disk is full."`.
  - `reasonTable` (parameterised, `arguments:` pairs of `(OSStatus, String)`): `-34` and `28` -> disk-full text; `-54`, `-61`, `-5000`, `13`, `1`, `30`, `kAudioFilePermissionsError` -> permission text; `-45`, `-47`, `-49`, `16`, `26` -> locked text; `-43`, `-120`, `2`, `20` -> missing-folder text; `-1` with fallback `"Failed to create audio file"` -> `"Failed to create audio file (error -1)."`.

  The texts are exact (use them verbatim; expose them as `static let diskFullReason`, `permissionReason`, `lockedReason`, `missingFolderReason` on `AudioExporter` so the tests reference the constants):
  - disk full: `"The disk is full."`
  - permission: `"You do not have permission to save in that folder."`
  - locked: `"The file is locked or in use by another app."`
  - missing folder: `"The folder does not exist."`

- [ ] **Step 2: Run to verify they fail**

  Run: `swift test --filter ExportWriterTests`
  Expected: build failure, `ExportWriter` / `ExportOutcome` not found.

- [ ] **Step 3: Implement**

  `AudioExporter`:
  - `static func reason(for status: OSStatus, fallback: String) -> String` with the table from Step 1 (the four rows; the fallback form `"\(fallback) (error \(status))."`). 2003334207 is not in the table.
  - On a create failure: if `url.deletingLastPathComponent()` is not an existing directory (`fileExists(atPath:isDirectory:)`), the reason is `missingFolderReason`; otherwise `reason(for: status, fallback: "Failed to create audio file")`.
  - In `write`, throw `NSError(domain: "AudioExporter", code: Int(status), userInfo: [NSLocalizedDescriptionKey: reason(for: status, fallback: ...)])` with fallbacks `"Failed to create audio file"` (create) and `"Failed to write audio data"` (write and close).
  - Replace `defer { AudioFileClose(file) }` with an explicit close on every path after a successful create; if the write or the close failed, close first (if not already closed), then `try? FileManager.default.removeItem(at: url)`, then throw. A create failure removes nothing.

  `ExportWriter` (new file): each function calls `AudioExporter.write` / `data.write(to:)` in a `do / catch`, collecting `ExportFailure(fileName: url.lastPathComponent, reason: error.localizedDescription)`. `writeMIDI` records `FileManager.default.fileExists(atPath:)` before writing and removes the file on a throw only if it did not exist before. `alertMessage` joins the failure lines and, when `isAudioStems`, appends `"\(attempted - failures.count) of \(attempted) stems were written."`, all with `"\n"`.

  Expected on macOS 27: a missing folder and a directory at the path both return 2003334207 (handled by the folder check and the generic text), a 0o555 folder returns -54 (permission row). Any other unmapped code: see Rulings.

- [ ] **Step 4: Run to verify they pass**

  Run: `swift test --filter ExportWriterTests` then `swift test --filter "AudioExporterTests|MIDIExporterTests"`
  Expected: all pass.

- [ ] **Step 5: Xcode project and docs**

  Run `xcodegen generate`; `git status` shows `GroovyBox.xcodeproj/project.pbxproj` changed with `ExportWriter.swift` added. In `docs/testing.md` add after the `AudioExporterTests` row:
  `| ExportWriterTests | Export/ExportWriter, AudioExporter.write errors | Mix, stems and MIDI into a writable folder (no failures, files exist), a missing folder and a read-only folder (one failure per file, file name and reason, nothing left behind), a partial stems failure keeps the written stems and counts them, a create failure leaves the existing path alone, the alert text, the OSStatus reason table |` (in the table's backtick style).

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Export/AudioExporter.swift Sources/GroovyBox/Export/ExportWriter.swift Tests/GroovyBoxTests/ExportWriterTests.swift docs/testing.md GroovyBox.xcodeproj
git commit -m "fix: export writes report each failed file with a reason"
```

---

### Task 2: Export view shows the alert and stays open

**Files:**
- Modify: `Sources/GroovyBox/Export/ExportView.swift` (`exportAudio` ~226-277, `exportMIDI` ~279-306, `body` ~55-214; the bookmark `try?` at ~318 stays)
- Modify: `Sources/GroovyBox/Models/ReleaseNotes.swift` (DRAFT entry, end of `changed:`)

**Interfaces:**
- Consumes: `ExportWriter.writeMix(_:to:format:)`, `writeStems(_:into:format:)`, `writeMIDI(_:to:)`, `ExportOutcome.succeeded`, `ExportOutcome.alertMessage` (Task 1).

- [ ] **Step 1: Wire the writer**

  - Add `@State private var failedExport: ExportOutcome?`.
  - Add `private func finish(_ outcome: ExportOutcome)`: on `outcome.succeeded` set `isPresented = false`, otherwise set `failedExport = outcome` (sheet stays open).
  - Stems: `finish(ExportWriter.writeStems(render(.stems), into: folder, format: audioFormat))`. Mix: `if let mix = render(.mix).first { finish(ExportWriter.writeMix(mix, to: url, format: audioFormat)) } else { isPresented = false }` (today's behaviour when nothing renders). MIDI: `finish(ExportWriter.writeMIDI(data, to: url))`. Remove the trailing `isPresented = false` lines these replace; no `try?` remains on a write.
  - On the outer `VStack` in `body`, after `.frame(width: 700)`, add the alert in the pattern of `SoundPresetMenu.swift:71`:

```swift
.alert("Export failed",
       isPresented: Binding(get: { failedExport != nil },
                            set: { if !$0 { failedExport = nil } })) {
    Button("OK", role: .cancel) {}
} message: {
    Text(failedExport?.alertMessage ?? "")
}
```

- [ ] **Step 2: Release note**

  Append to `changed:` of the DRAFT entry:
  `"A failed export now says so: an alert names each file that could not be saved and why, and the export window stays open so you can pick another folder."`

- [ ] **Step 3: Verify**

  Run: `swift build` (no warnings from `ExportView.swift`), then `grep -n "try?" Sources/GroovyBox/Export/ExportView.swift` -- expected: only the bookmark line (~318). Then the full suite: `swift test` -- expected: all pass. Then the `groovy-verify` gate.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Export/ExportView.swift Sources/GroovyBox/Models/ReleaseNotes.swift
git commit -m "fix: show an Export failed alert and keep the sheet open"
```

Manual check for the user's batch test (not automated): export stems into a folder made read-only in Finder (Get Info > Sharing & Permissions: Read only) -- the alert lists each stem with "You do not have permission to save in that folder." and "0 of N stems were written."; OK leaves the sheet open; exporting again to a writable folder closes it.

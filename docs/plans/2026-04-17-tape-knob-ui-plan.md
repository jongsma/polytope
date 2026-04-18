# Tape Knob UI Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make SAT A / SAT K knobs feel responsive across their full range and add the missing SPEED knob to the TAPE section of the FX panel.

**Architecture:** Two UI-only edits in `Sources/GroovyBox/Views/FXPanel.swift`. The state variable `tapeSpeed` already exists and is wired through `pushAnalogState` and the TapeObserver `.onChange`; only the `KnobView` itself is missing. `curve: 2.0` redistributes knob travel toward the audible (low) end of the SAT A / SAT K ranges.

**Tech Stack:** SwiftUI, `KnobView` with existing `curve:` parameter support.

**Spec:** `docs/plans/2026-04-17-tape-knob-ui-design.md`

---

## Pre-flight

Three tasks. All on `main`. UI-only; no tests to add, no DSP change. Manual audio verification at the end.

---

### Task 1: Replace the TAPE knob row with the new layout

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift` (around lines 912-921)

Adds `curve: 2.0` to SAT A and SAT K, and inserts a new SPEED knob between DRIVE and SAT A.

- [ ] **Step 1: Replace the TAPE HStack**

Find this block in `Sources/GroovyBox/Views/FXPanel.swift` (around lines 912-921, inside the `tapeSection` `@ViewBuilder`):

```swift
            HStack(spacing: 12) {
                KnobView(label: "DRIVE", value: $tapeDrive, range: 0.5...4, color: GroovyTheme.accent)
                KnobView(label: "SAT A", value: $tapeSatA, range: 0.1...2, color: GroovyTheme.accent)
                KnobView(label: "SAT K", value: $tapeSatK, range: 0.1...5, color: GroovyTheme.accent)
                KnobView(label: "HEAD", value: $tapeHeadBump, range: 0...8, color: GroovyTheme.accent)
                KnobView(label: "WOW", value: $tapeWow, range: 0...0.02, color: GroovyTheme.accent)
                KnobView(label: "FLUT", value: $tapeFlutter, range: 0...0.01, color: GroovyTheme.accent)
                KnobView(label: "NOISE", value: $tapeNoise, range: 0...0.05, color: GroovyTheme.accent)
                KnobView(label: "MIX", value: $tapeMix, range: 0...1, color: GroovyTheme.accent)
            }
```

Replace with:

```swift
            HStack(spacing: 12) {
                KnobView(label: "DRIVE", value: $tapeDrive, range: 0.5...4, color: GroovyTheme.accent)
                KnobView(label: "SPEED", value: $tapeSpeed, range: 0...2, color: GroovyTheme.accent)
                KnobView(label: "SAT A", value: $tapeSatA, range: 0.1...2, color: GroovyTheme.accent, curve: 2.0)
                KnobView(label: "SAT K", value: $tapeSatK, range: 0.1...5, color: GroovyTheme.accent, curve: 2.0)
                KnobView(label: "HEAD", value: $tapeHeadBump, range: 0...8, color: GroovyTheme.accent)
                KnobView(label: "WOW", value: $tapeWow, range: 0...0.02, color: GroovyTheme.accent)
                KnobView(label: "FLUT", value: $tapeFlutter, range: 0...0.01, color: GroovyTheme.accent)
                KnobView(label: "NOISE", value: $tapeNoise, range: 0...0.05, color: GroovyTheme.accent)
                KnobView(label: "MIX", value: $tapeMix, range: 0...1, color: GroovyTheme.accent)
            }
```

The state variable `tapeSpeed` already exists at the top of the `FXPanel` struct (search `@State private var tapeSpeed: Double = 1`). The `pushAnalogState` dict already sets `"tape_speed": tapeSpeed`. The TapeObserver `.onChange` already watches `tapeSpeed`. The only missing piece was the knob, which this step adds.

- [ ] **Step 2: Build the app**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | tail -5`

Expected: `Build complete!` with no errors. `KnobView` supports `curve:` (see `Sources/GroovyBox/Views/KnobView.swift:10`) so no compile error on the new argument.

- [ ] **Step 3: Run the test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 252 tests still pass. UI-only edit; no test count change, no regression. If the pre-existing `ClapEngineTests.bodyLayersDensity` RNG flake trips, re-run once to confirm it's unrelated.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "$(cat <<'EOF'
fix: add SPEED knob and curve SAT A/SAT K response on TAPE

Add the missing SPEED knob (0/1/2 = 7.5/15/30 ips) to the tape
section -- the state var and param-push plumbing already existed,
only the knob was missing. Apply curve: 2.0 to SAT A and SAT K so
knob travel concentrates in the audible lower portion of each
value range, making the knobs feel responsive end-to-end instead
of bunched on the left.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

- [ ] **Step 5: Do NOT push.**

---

### Task 2: Manual audio verification (USER)

**Files:** none.

- [ ] **Step 1: Run the app**

Run: `cd /Users/grandcru/git/groovy-box && swift run`

- [ ] **Step 2: Exercise the new controls**

1. Enable TAPE. Confirm a new SPEED knob is visible between DRIVE and SAT A.
2. Sweep SPEED across its full range. Wow/flutter rate and low-mid character should audibly change (240 Hz / 120 Hz / 60 Hz head bump centers at speed 0 / 1 / 2 respectively; default is 1).
3. Sweep SAT A from min to max. Audible character change should be spread across the knob travel, not bunched at the left edge.
4. Sweep SAT K similarly.
5. Confirm no visual crowding or layout issues in the TAPE row now that it has 9 knobs.

- [ ] **Step 3: If any control feels wrong or the layout breaks, report**

Do not auto-revert. Report findings before continuing.

No commit in this task.

---

### Task 3: Update TODO.md

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Add entry under Done (post-v0.5)**

Append to the existing `## Done (post-v0.5)` section, below the other recent bullets (Karplus, Spring, typed params, tape finetune):

```markdown
- [x] Tape knob UI fixes -- add SPEED knob (7.5/15/30 ips), apply curve: 2.0 to SAT A and SAT K so knob travel concentrates in the audible zone
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "$(cat <<'EOF'
docs: log tape knob UI fixes in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done-when checklist

- [ ] `swift build` clean.
- [ ] `swift test` green (252 tests, 25 suites).
- [ ] Manual audio (Task 2): SPEED knob visible and audible; SAT A / SAT K responsive across full knob travel.
- [ ] TODO.md updated.
- [ ] No push yet -- wait for explicit "push" from user.

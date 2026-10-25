# Thread-Safe Pattern Rendering — Design

> Note 2026-10-20: this describes the old Python prototype. In the Swift app, "no lock on the audio thread" now holds: see `docs/plans/2026-10-20-audio-thread-safety-design.md`.

## Goal

Fix the thread safety issue where `self.pattern` is shared between the GUI thread and render worker thread without synchronization.

## Problem

`_render_worker()` reads `self.pattern` via `_render_now()` while the GUI thread mutates it freely (toggling steps, randomizing sounds, adjusting knobs). This can cause corrupted reads, IndexErrors, or audio glitches.

The comment on line 973 says "Snapshot pattern state" but no snapshot is taken.

## Solution

Use `copy.deepcopy(self.pattern)` in `_render_worker()` before rendering. This creates a fully independent copy that the render thread reads from while the GUI thread continues mutating the original.

### Changes

Two `_render_worker()` functions exist in gui.py (duplicate code blocks around lines 971 and 1238). Both get the same fix:

Replace:
```python
audio = self._render_now()
```

With:
```python
snap = copy.deepcopy(self.pattern)
audio = render_pattern(snap, bpm=self.bpm.get(), track_gains=self._get_gains())
```

`_render_now()` remains unchanged for GUI-thread callers (save/export actions).

### Performance

Pattern contains ~500 Python objects (dicts, lists of floats). Deepcopy takes ~0.1-0.3ms, negligible compared to audio rendering.

### Testing

Add a test confirming deepcopy produces an independent Pattern (mutations to the copy don't affect the original).

### Not in scope

- Refactoring the duplicated `_play` methods in gui.py
- Locking `self._dirty` (benign race — worst case: one extra or skipped render)
- `self.bpm.get()` / `self._get_gains()` (tkinter DoubleVar.get is thread-safe)
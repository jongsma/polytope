# Release Notes and Version for v0.9 -- Design

Status: **approved by the user** (2026-11-05: "before send out we need to look at the What's New section"; 0.8.0 build 3 was never uploaded).

## Why

v0.9 goes out to more TestFlight testers once this batch is merged. The What's New window reads `Sources/GroovyBox/Models/ReleaseNotes.swift`. Its only draft entry is still labelled 0.8.0 build 3 (dated 2026-10-31) and has grown into a long changelog of everything since 0.8.0 build 2. That build was never uploaded, so the 0.9 entry takes it over.

## Goals

1. **Version.** `MARKETING_VERSION` becomes 0.9.0 and `CURRENT_PROJECT_VERSION` becomes 4 in `project.yml` (regenerate the Xcode project), and in the SwiftPM build too if it carries a version.
2. **One entry for 0.9.0 (4).** The draft becomes the 0.9.0 entry, rewritten for testers:
   - short items, grouped with the headline features first (PITCH, envelopes, live recording, presets, velocity, track lengths and pages, background export, the manual, the filter models), then smaller changes;
   - plain language with no internal names, following the file's rules;
   - known issues limited to those still true.
3. **The user edits it.** The entry keeps the `// DRAFT` marker until the user has read and approved the text (docs/TESTFLIGHT.md). The batch report asks for that review.

## Non-goals

- Changes to the What's New window itself.

## Claude's calls

- **Build number:** build 4 keeps build numbers increasing across versions. App Store Connect would accept 1 for a new version, but a single rising build number is simpler to track.
- **Length:** at most about 12 "New" items and 8 "Changed" items. Smaller changes are grouped into one line each.
- **Last in the batch:** this goes after the known-issues item, so the notes cover everything.

## Done when

1. Tests show the newest release-note entry is 0.9.0 (4), and the app's bundle version matches it (the existing release-note tests, updated). The What's New tests stay green.
2. `project.yml` and the generated project carry 0.9.0 / 4.

The text itself is judged by the user before the archive.

# Release Notes and Version for v0.9 -- Plan

Spec: `docs/plans/2026-11-05-release-notes-09-design.md`.

## Steps

1. Version: `MARKETING_VERSION` 0.9.0 and `CURRENT_PROJECT_VERSION` 4 in `project.yml`, `xcodegen generate`, the draft entry's `BuildID` to 0.9.0 (4) in the same commit (`ReleaseNotesTests.projectBuildHasEntry` ties them), and the version table and release-note step in `docs/TESTFLIGHT.md`. SwiftPM carries no version.
2. Rewrite the `// DRAFT` entry as 0.9.0 (4), dated 2026-11-06: at most about 12 New items (headline features first: PITCH, envelopes, live recording, presets, velocity, track lengths and pages, background export, the manual, filter models, per-hit noise, then the rest grouped), at most about 8 Changed items, and known issues still true per TODO.md. Plain tester language, no internal names.
3. `swift test --filter ReleaseNotes`, `--filter WhatsNew`, then the full `swift test`.

## Done when

- The newest entry is 0.9.0 (4) and matches `project.yml` and the generated project (release-note tests green); What's New tests green; full suite green.
- The entry keeps `// DRAFT` for the user's edit before Archive.

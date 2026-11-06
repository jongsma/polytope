# v0.9 Clean-ups: Streamed-Engine Follow-ups and Crash Reporting -- Design

Status: **built** (2026-11-05; approved by the user 2026-11-04).

## Why

The user wants every v0.9 item done before the beta goes further. Apart from the specced items (PitchShift, trigger envelopes, live recording), v0.9 holds:

- the small follow-ups the realtime-voices rounds (B2-B5) and LFO work left in `TODO.md` under the tester A batch;
- the crash-reporting line.

None of these changes what a user sees. A few change the sound slightly, which is allowed under the beta rule.

## A. Streamed-engine and modulation follow-ups

Each item below is an open `TODO.md` sub-item (v0.9, tester A batch, LFO destinations), fixed as described.

1. **noteHz sanitising.** The pitch / detune override in `renderVoice` respects `SlotInfo.target`, and `noteHz` is sanitised (finite, clamped to a sane range) at trigger, calibrate and `render_hit`.
2. **Sample-rate caps.** `PitchSweepVoice::kKSCap` and Waveguide's line cap are derived from the sample rate instead of assuming 44.1 kHz. `VosimStreamTests`' 4410-sample window is derived the same way.
3. **CPU trims, bit-identical:**
   - MetallicPartials skips the FM and carrier phase advance while `plate_shimmer` is off;
   - Modal guards `strikeEnv.set` (no call after the strike ends or without a change);
   - KarplusStrong hoists `pow(2, bend / 12)` and `tanh(bias)` out of the per-sample loop when they do not change;
   - Scanned hoists `dt` and the `nl > 0.001f` branch out of the mass loop;
   - VOSIM skips the `powf` when the brightness exponent is 1.

   Each must leave the stream tests and identity guards unchanged.
4. **Shared FM / PD output stage.** FM2Op, FM4Op and PhaseDist share one output-stage helper (high-pass, saturate, peak), bit-identical.
5. **LayeredTransient `body_layers`.** The Double-to-Float conversion matches Swift's `Int(...)` truncation just below an integer.
6. **`StreamedEngines.isTarget`** caches its key array per engine instead of rebuilding it for every knob.
7. **Note indices.** Tonal note indices for streamed tracks are precomputed at publish (ruling 4), so the callback does no per-step string lookup.
8. **Per-hit noise.** Each streamed hit and each stem gets its own noise seed, derived from the track and a hit counter, with per-seed level handling so the level does not change. Stochastic stems A and B, and successive hits, no longer play identical noise. The sound changes (beta rule) and the identity guards are re-recorded on purpose.
9. **Calibration latency.** Measure Waveguide and Scanned recalibration latency in release. If a knob change takes longer than about 50 ms to be heard, calibrate the playing note first and the other notes after it.
10. **Choke vs deferred trigger.** A choke cancels a streamed trigger that is still deferred to a later block.
11. **Euclidean delay crossfade.** Changing STEPS or TAPS during TIME modulation crossfades the taps instead of swapping them (no click).
12. **Mix target picker.** `pan` is hidden for multi-stem tracks and `panSpread` for single-stem tracks in the target picker (both are silent there today).
13. **Waveguide delay gains.** `lineGains` follow the slewed offsets, not the target offsets.
14. **Reverb sample-rate change.** The slews snap to the new values instead of gliding.
15. **Assign mode and the editor.** Closing the editor while assigning ends assign mode, so the grid is never left disabled.
16. **Test follow-ups:**
    - fill the `targetIsAudible` gaps;
    - extend `rangesInsideClamp` to all targets;
    - seed the stress-test RNG;
    - add a Euclidean return-to-base test;
    - add trailing-glide coverage on all 11 effects;
    - make the BlockRamp `zeroLength` test bite;
    - fix the B5 test-comment nits;
    - add the `Vosim.cpp` unreachable-guard comment.

**Not in this item:**
- The click-sweep proof gaps (B2-B5): they need a new slope-discontinuity metric, a research item kept in `TODO.md`. Their ear-checks go to the hand-check list.
- "Forward compatibility: older builds drop bindings": no fix is possible in an old build. Note it in the manual.

## B. Crash reporting

TestFlight crash reports already reach Xcode Organizer. They are only readable when each archive ships its debug symbols.

1. `project.yml` sets `DEBUG_INFORMATION_FORMAT = dwarf-with-dsym` for Release, so every archive keeps its dSYM (regenerate the Xcode project).
2. `docs/TESTFLIGHT.md` gets a "Crash reports" section: where crashes appear (Organizer > Crashes, and TestFlight feedback with a crash), how to check a build's dSYM was uploaded, and how to symbolicate a report by hand when needed.
3. No third-party crash SDK (no external dependencies).

## Non-goals

- Envelope followers (moved to v0.10), the tester questions still waiting for answers (EQ, the solo bug), and the New Pattern hand checks (the user's).
- The community chat (see Community, below): it needs the room to exist first.

## Done when

1. The full suite passes. Each bit-identical change (A3, A4, A6, A7) leaves every identity guard unchanged. A8's noise test shows stems A and B, and two successive hits, differ while their RMS levels stay within 0.5 dB. A10 has a test where a choke cancels a deferred trigger. A11 has a click test. A1 has a test that a NaN or huge `noteHz` renders finite audio.
2. The release bench shows no case slower. `project.yml` and the generated project carry `dwarf-with-dsym` for Release. `docs/TESTFLIGHT.md` has the crash-report section.

No `Check: hand` (the A8 noise change and the click-proof ear checks go to the batch hand-check list).

## Community (for the user)

The `TODO.md` plan is a Matrix room on `matrix.codeberg.org` and a Codeberg to Matrix bridge. Both are set up by the user outside the app. When the room exists, a one-line Help menu item ("Join the Polytope Beta Chat") opening its link can be added as a tiny follow-up.

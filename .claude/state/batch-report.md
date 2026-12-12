# Batch report: loop/batch-2026-12-09

Branch: `loop/batch-2026-12-09`, base `020b0d7` (main).

## FX to C++ 1/4 (2026-12-10)
The track FX chain now runs in C++ (`TrackFX`, ABI 15): filter, CRUSH and STUTTER on every track and the master lane, plus a C++ port of the send / bypass gate (built, wired in item 2). The Swift versions stay as the reference (`TrackFXChain.referenceMode`). CRUSH and STUTTER are bit-identical to Swift in every fidelity case (block sizes 1-5000, discontinuities, modulation, hostile values); the gate is within -144.5 dB; whole-app renders (mix, stems, LFOs, envelopes, bypass) are bit-identical, no hash moved; zero audio-thread allocations. Interleaved benchmark: mean +0.2% (noise), FX-on cases within +-1.2%. 2595 tests.
Rulings:
- The chain owns the filter bank; `FilterBank` borrows it. If wrong: small refactor.
- The gate is ported and proven but not wired until item 2. If wrong: none to sound.
- C++ clamps BITS to 0...30 (31-62 only reachable from corrupt presets). If wrong: those presets differ.
- Stutter capacity 4 x sample rate (capped 96 kHz); fidelity proven at 44.1 kHz.
- Master lane ignores modulation and voices on both paths. If wrong: master LFO routing would need the guard removed.
- FX settings are published as `FXControls` straight from the UI state (no FXState per edit).
- Gotcha added: judge CPU only from interleaved A/B benchmark runs.
No hand check (bit-identical).

## FX to C++ 2/4 (2026-12-10)
Every delay (Euclidean, BBD, Per-Band, Pitch-Shift, Waveguide) and its send / bypass gate now run in the C++ track lane, live and in export; the Swift delays stay as the test reference. Everything is bit-identical to the Swift reference (fidelity at block sizes 1-4096, type switch, bypass, gate, BPM change, reset; whole-app mix, stems, LOOP, RING OUT; export equals playback), zero audio-thread allocations. Interleaved benchmark: mean -2.7%, every delay case faster (BBD -23%, modulated delays -17%). 2698 tests.
Your decision (option 1): the Swift gate's Apple routines (`vDSP_vramp`, `vclip`, `vsmsa`, `vma`) were replaced with plain loops shared with C++, so both match exactly. That moved today's sound slightly (peak, bypass toggle | send open/close): Modal reverb -96.3 | -115.8 dB, Pitch-Shift delay -101.8 | -113.4 dB, Per-Band delay -115.5 | -132.5 dB, all others -122 dB or lower. One fingerprint re-recorded: `HandoffIdentityTests.liveEditScriptIdentity`, -83 dB (the gate change itself is -141 dB; the master Tape / Transformer / Valve stages amplify it).
Rulings:
- Full-state adoption: every delay publish hands over the bank too, so the C++ never borrows a freed bank. If wrong: none (stricter than needed).
- Euclidean keeps the Swift quirk of building its tap grid at a literal 44100 (mirrored, noted for the VST3 project). If wrong: wrong tap spacing at other host rates.
- NaN or infinite BBD drive / LFO rate and unclamped Per-Band mix / filter give NaN or a frozen wet path identically on both sides (recorded, no clamp). If wrong: only reachable from corrupt presets.
- Gate scratch moved off the lane (CPU); PhaseDist's +4.2% judged code layout (gone after a layout-only rebuild, -0.15% over 7 pairs). If wrong: PhaseDist about 4% more CPU.
- Items 3 and 4 must be bit identical (no -120 dB fallback through the analog master stages).
- Gotchas added: Apple vector routines in a Swift reference; large inline per-lane scratch.
Hand check (sound changed above -120 dB):
1. Pitch-Shift delay on a track: toggle FX bypass a few times, and open / close the send.
2. Modal reverb: the same.
3. Per-Band delay: the same.
4. A full mix with master Tape, Transformer and Valve on: toggle a track's FX bypass.
Listen for clicks or any change in the fades; expected: nothing audible.

## FX to C++ 3/4 (2026-12-10)
The six per-track reverbs (FDN, Spring, Diffusion, Granular, Plate, Modal) now run in C++, live and in export, and pass 3 of the render callback (track FX, delay, reverb, meters, the sum into the master) is one C++ call; the Swift reverbs stay as the test reference. Everything is bit-identical to the Swift reference, in debug and in release (0 differing samples at 44.1 / 48 / 96 kHz, modulated Modal and Spring included); no fingerprint moved; zero audio-thread allocations. Interleaved benchmark: every case faster, mean -13.3%, reverb cases -18 to -39%, delay cases about -24%. 2833 tests.
Rulings (19 in the plan; the ones that matter):
- Each reverb unit is owned by a Swift object in the published slot and freed on the UI thread. If wrong: a C++ ref count later.
- The track buffers became one Swift-owned block (`TrackBuffers`) so one C++ call can reach every track. If wrong: no sound change.
- The sum into the master stays at the end of pass 3 for now; item 4 may move it. If wrong: one loop moves.
- Meter peaks computed in C++; for a NaN block the meter may read differently (never the audio).
- The reverbs' accumulating ramps stay as Swift writes them (no portable-ramp rewrite, so no sound change).
- Corrupt presets: where Swift would crash (`Int` of NaN mode count), C++ saturates instead.
- The C++ reverbs cap the sample rate at 96 kHz (noted for the plugin project).
Gate change: the `groovy-verify` release step now also runs `ReleaseFidelity` (the only release-build proof of bit identity), and the CLAUDE.md benchmark line says the same.
Gotcha added: Darwin's libm rewrites (fused sin/cos, `exp2f`) must be matched in C++ ports.
No hand check (bit-identical; no Apple routine swapped).

## FX to C++ 4/4 (2026-12-11)
The master bus now runs in C++, live and in export: Compressor with the NY parallel mix, Tape, Transformer, Valve (with the 4x oversampler), Console Bus and Limiter, plus the final soft clip and the master meters. Pass 4 of the render callback is one C++ call. The Swift stages stay as the test reference. Every stage and the full chain match the Swift reference exactly, in debug and in release (0 differing samples at 44.1 / 48 / 96 kHz, every tape speed, core, tube and channel count). There are zero audio-thread allocations. Benchmark (interleaved): mean +0.2%; the master cases are 4-6% faster with the analog stages on. With only the default compressor and limiter on, a small cost of 0.3-0.8% remains (about 2-3 us per callback, 0.02% of the budget). 3001 tests.
Your decision (option 1) applied here: the Apple `vvtanhf` soft clip and the fused `vDSP_vsma` in the compressor's NY mix were replaced on both sides with plain loops (a self-written portable tanh). The soft clip change is -138 to -147 dB (19 fingerprints re-recorded, each with its old value pinned).
Rulings (25 in the plan; the ones that matter):
- Each chain has one C++ unit, owned by a Swift object in the published slot and freed on the UI thread. If wrong: a C++ ref count later.
- The sum into the master stays at the end of pass 3. Pass 4 is lane FX, chain, soft clip, meters and copy. If wrong: one loop moves between two calls.
- The portable tanh is cephes-style, written identically in Swift and C++, branch-free so it vectorises. The faster Pade fallback was not needed. If wrong: about 1 us per callback.
- The per-sample libm `tanhf` inside Tape, Transformer, Valve and Console stays libm on both sides. Swapping it would change today's sound by about -80 dB through the 20-30 Hz high-passes. Noted for the VST3 project. If wrong: a Windows build may differ there until golden tests run.
- The oversampler taps are a C++ table of bit patterns copied from Swift (no libm). If wrong: none.
- Corrupt presets: where Swift would crash (`Int` of a NaN tape speed / core / tube / channels), C++ clamps instead.
- The master units share the 96 kHz rate cap (noted for the plugin project).
- The Swift reference FX stay after the batch as the fidelity reference. A future sound change is made on both sides in one item. If wrong: dead code you may later choose to delete.
Notes for later (not done, possible follow-up items):
- A NaN reaching the compressor or tape envelope poisons it until reset (the limiter then holds the ceiling as DC). This was already true in Swift and is ported faithfully.
- Stem exports still run the full master bus (4x Valve included) and throw it away, as before. A possible export speed-up.
Gotcha adjusted: "Tests must check what the app actually published" now also covers a test's frozen copy of production code (the `swiftPass4` copy drifted).
Hand check:
5. Compressor MIX below 100% (NY parallel) with Tape, Transformer or Valve on: -78.2 dB at MIX 0.6, -80.7 dB at MIX 0.9 against the old build. No factory preset uses it (all are MIX 100%). Turn MIX to about 60% on a full mix with Tape on, and listen for any change in the character; expected: nothing audible.

## Ultrareview (2026-12-11)
Two cloud reviews covered the production code only (the full batch was over the 8,000-line limit): items 1-2 and items 3-4. Their build and test findings came from the review branches, which held no tests, Xcode project or docs; on the loop branch all were already fine. The real findings were cleanups with no change in sound, fixed in c01936c (3001 tests, AudioThreadSafety 73, ReleaseFidelity all zero differences):
- shared knob helpers in TrackFX.cpp;
- one FX controls mapping;
- one `clampRate` and one peak loop in DSPCore.h;
- three stale "removed in item 4" comments.

## Knob length glide (2026-12-12)
Fixes the clicks you heard. Turning a delay or reverb length knob by hand now glides at the same rate an LFO does, instead of jumping, so it bends the pitch briefly like tape rather than clicking. This covers Per-Band BASE / SPREAD, Waveguide FREQ / IMPED / preset, SIZE on FDN / Diffusion / Plate, Spring TENSION and FDN PREDELAY. Play, loading a session or preset, loading a sound preset (that track only) and exports still start exactly on the set lengths. C++ and the Swift reference stay bit identical; zero audio-thread allocations; 3018 tests. Benchmark: no measurable cost (a reversed-order rerun showed the first run's 0.5-3% rises followed run order; total of the 50 means 47.64 ms before, 47.59 ms after).
Rulings (23 in the plan; the ones that matter):
- Every hand turn glides, also when no LFO is on (before, only modulated lengths glided). If wrong: a long full-range BASE turn bends for about 2.6 s; a faster knob rate later.
- Length glides inside a feedback loop (Waveguide FREQ across a resonance, reverb SIZE / TENSION / PREDELAY down) can swell the level briefly; they are held to exactly what the LFO path already does, not made quieter. If wrong: a level limiter on the glide later.
- A "snap epoch" in each delay / reverb config (ABI 19) makes Play and loads start fresh; a sound preset load bumps only its own track. If wrong: a load that should glide snaps, or the reverse.
- Per-Band reset and BBD, Euclidean and Pitch TIME are unchanged (they had no click).
Gotcha added: a click test can pass with the click still there (whole-period steps, a burying tail).
Hand check (play a pattern with a steady sound into the effect, turn the knob while it plays):
6. Per-Band BASE and SPREAD: turn slowly and quickly; expect a tape-like pitch bend, no crackle.
7. Waveguide FREQ, IMPED and the preset menu: same, no click.
8. FDN, Diffusion and Plate SIZE, Spring TENSION, FDN PREDELAY: no crackle. A quick full-range turn down (Plate / Diffusion SIZE, Spring TENSION top to bottom) gives a strong upward bend and a short level rise (Plate about 0.35 to 1.0 over 0.2 s); that is the same as an LFO doing it.
9. Set a long delay, change BASE while stopped, press Play: the echoes start on the new length, no bend. Same when loading a sound preset with the same delay type while playing.
10. With an LFO on a length knob, Stop and Play quickly: a tail left over from before Stop can jump once at Play (accepted).

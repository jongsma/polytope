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

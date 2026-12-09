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

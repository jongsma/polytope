# Post-migration clean-up: drop the Swift FX, then fix the mirrored quirks

Status: specced 2026-12-12 with the user, two Loop queue items (A, then B).

## Why

Since the FX-to-C++ batch (merged 2026-12-12, `v0.9.2-10`) every effect exists twice: the C++ unit the app plays and the Swift reference it is held to bit for bit. That doubles every DSP change (the knob glide item touched 12 files for 6 effects), and the C++ copies faithfully keep Swift's quirks. The plugin (AU / VST3) needs the C++ to stand on its own and to run off Apple's libm.

## Item A: replace the Swift FX reference with stored C++ renders

Goal: no sound change; the Swift FX and everything that only exists to compare against them are gone, and the C++ sound is pinned by committed audio fixtures.

Decided with the user:
- **Fixtures are stored audio with a tolerance**, not hashes: short float renders committed under `Tests/GroovyBoxTests/Fixtures/` (keep the total to a few MB; mono or stereo `Float32` raw or WAV, the builder's call), compared within -120 dB peak. They must still pass on a build whose libm differs slightly (Windows / VST3 later), and a failure reports how big the change is.
- **The Swift yardstick is given up knowingly**: afterwards the tests show that the sound changed, not that it is right. Every fixture records how it was made (effect, settings, modulation, sample rate, length) in a manifest so it can be re-recorded on purpose.

Scope:
- Record, from today's C++ (bit identical to Swift today), one fixture per case the fidelity suites cover now: every track effect (CRUSH, STUTTER, the five delays, the six reverbs), every master stage and the full chain, with the modulation, type switch, bypass, gate, BPM change and reset cases, at 44.1 / 48 / 96 kHz where the suites test them. Merge cases where one render covers several checks; keep the fixture size down.
- Replace the Swift-vs-C++ fidelity suites (`DelayFidelity`, `ReverbFidelity`, `MasterFidelity`, `Pass4Fidelity`, `MasterChainFidelity`, `ReleaseFidelity` and their helpers) with fixture tests. `ReleaseFidelity` becomes a release-build fixture check (the gate's release step keeps running it).
- Delete the Swift FX DSP (`DelayEffect`, `ReverbEffect`, the master stages and their Swift-only primitives), `referenceMode`, the legacy measuring seams, and the frozen test copies (`swiftPass4` and similar). Keep any Swift DSP primitive still used by the Swift reference **synth engines** (they stay: CLAUDE.md layer rule).
- Tests that measured behaviour through the Swift FX (click tests, glide probes, `KnobStepClick`, probe helpers) move to the C++ units, which most already render.
- Docs: CLAUDE.md (the "Swift engine stays as the seeded reference" line for FX, the C++ rules mentioning bit identity with Swift FX), `docs/testing.md`, `docs/engines/*` "Swift notes", CONTRIBUTING (adding an effect no longer means two copies).

Done when: the Swift FX sources and the Swift-vs-C++ FX fidelity suites are gone; every case they covered has a fixture test that passes within -120 dB and goes red when the C++ output is changed by a known -100 dB perturbation (one proof per fixture family); whole-app render hashes do not move; zero audio-thread allocations; release benchmark means do not rise.

Not in scope: any sound change (that is item B); the Swift reference synth engines.

## Item B: fix the mirrored quirks, one at a time

Goal: the C++ FX lose the Swift quirks that matter for the plugin or for sound, each as a separate measured change.

Decided with the user: **fix all of them, measure each**. Each fix records its measured difference (peak dB against the previous render) in its commit and in the plan's As built, and re-records the item A fixtures it moves (named, with the difference). Anything louder than -60 dB goes on the hand-check list with what to listen for. Beta may change old sound (memory: beta breaking changes).

The list (order is the builder's, smallest first):
1. Euclidean delay's tap grid computed at a literal 44100 Hz: use the host rate.
2. Darwin libm sites made portable: per-sample `tanhf` in Tape, Transformer, Valve and Console, fused sin/cos, `exp2f`. Use portable implementations (the existing `PortableTanh.h` pattern) so a Windows build matches. Expected around -80 dB.
3. NaN poisoning: a NaN reaching the compressor or tape envelope holds it until reset (the limiter then holds the ceiling as DC). Guard so a non-finite value resets that envelope instead.
4. The reverbs' accumulating ramps: replace with ramps that land exactly on their targets.
5. The 96 kHz sample-rate cap on the reverbs and master units: raise to 192 kHz (plugin hosts run there), with buffers sized at create time.
6. The duplicate inline rate clamp in `TrackFX.cpp`: use the shared `clampRate`.

Done when: each of the six has its own commit with its measured difference; the fixtures it moves are re-recorded and named; a test per quirk proves the fix (Euclidean taps at 48 and 96 kHz sit at the same times in milliseconds as at 44.1 kHz; a NaN input recovers within one block; ramps hit their target exactly; a 192 kHz render works and allocates nothing on the audio thread); zero audio-thread allocations; release benchmark means do not rise more than 2 %. Check: hand (items over -60 dB).

Depends on: item A (so each fix is made once, in C++).

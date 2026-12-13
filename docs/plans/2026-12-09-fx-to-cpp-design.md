# Effects to C++ (track FX and master bus)

Date: 2026-12-09. Status: design, approved with the user in conversation (incl. the builder-check calls); items 1-4 built (item 1 2026-12-09, items 2-3 2026-12-10, item 4 2026-12-11): every FX, the master bus and passes 3 and 4 run in C++. The Swift FX reference was deleted in post-migration clean-up A (2026-12-13, `docs/plans/2026-12-12-post-migration-cleanup-a-plan.md`): the C++ FX are pinned by stored fixtures in `Tests/GroovyBoxTests/Fixtures/`.

## Intent

Every synth engine and the filter already render in the C++ core (`GroovyDSP`); the rest of the effects still run in Swift: CRUSH, STUTTER, the delays (all but PitchShift's core), the six reverbs, the send / bypass gate, and the whole master bus. This project moves them to C++ so the Swift render callback becomes glue only (read published state, trigger voices, call C++). It is the prerequisite for the plugin project: Polytope as an **AU and, eventually, a VST3** plugin (user). Replaces the `TODO.md` backlog line "Move crush, stutter, delay and reverb to C++", which left out the master bus.

## Goals

- Track FX in C++: CRUSH, STUTTER, the delays (BBD, Euclidean, PerBand, Waveguide, the PitchShift wrapper, the shared delay frame), the reverbs (Diffusion, FDN, Granular, Modal, Plate, Spring), and `FXSendGate` with delay and reverb.
- The master bus in C++: the chain (Compressor -> Tape -> Transformer -> Valve -> Console Bus -> Limiter, the waveshaper oversampler), the track summing and the soft clip, so passes 3 and 4 of the callback run in C++.
- **Identical sound (user):** every moved effect is proven against its Swift version.
- No CPU regression.

## Non-goals

- Changing how any effect sounds, adding effects or parameters.
- The plugin itself (AU / VST3 wrappers, host automation, plugin presets).
- Moving the sequencer (pass 1), LFO computation or the mix ramps to C++ (see "VST3 notes").
- A C++ parameter store (approach 3, below): later, in the plugin project.

## Anti-goals

- Any audible change, or a fidelity test loosened to make a port pass without the user's ear on it.
- An allocation, lock or Apple API on the audio thread in the new C++ (the CLAUDE.md C++ rules hold, `GDSP_NONBLOCKING` on every audio-thread function).
- Apple-only APIs anywhere in `GroovyDSP` (vDSP, Accelerate, CoreFoundation): the core must stay portable C++20 for a later Windows VST3. It is today.

## Approaches

- **1. One effect at a time, Swift keeps the chain.** Each effect a C++ object behind its own C call; the Swift callback still runs the chain order, bypass logic and parameter handling. Rejected: that orchestration would have to be rebuilt for VST3 anyway.
- **2. C++ runs the whole chain, Swift publishes plain settings (chosen, user).** C++ owns each track's FX chain and the master bus in their fixed order. Swift keeps today's `TripleBuffer` publish path but publishes plain C structs (effect type, every parameter value, bypass flags, the prepared payloads, reset generations); C++ adopts them at block start and the Swift callback makes one C++ call per pass. A plugin wrapper fills the same structs.
- **3. C++ also owns the settings (a parameter store, UI setters).** Closest to plugin automation, but it rewrites the whole UI-to-audio path before the plugin project decides automation, presets and undo. Deferred to the plugin project, on top of 2.

## Proof of "identical" (user: prove it against the Swift versions)

- Each Swift effect stays as the reference (as the Swift engines did in B1-B5), callable from tests.
- Per effect: render the Swift and the C++ version from the same input, settings and modulation, over several settings per effect, including the discontinuities: a type switch, bypass on / off, the send gate opening and closing, a BPM change on a synced delay, a stage reset, long tails. The bar: **bit-identical where possible, never above -120 dB peak difference** (the engines' bar). A difference above -120 dB is a bug, not a tolerance to raise; if an effect truly cannot meet it, the item becomes `[?]` for the user's ear.
- The existing whole-app renders (export goldens, bit-identity guards, `OfflineRenderTests`) stay within the same bar; export still equals playback. Some guards are hashes (`CleanupRenderIdentityTests`, `HandoffIdentityTests`) and the soft clip's `vvtanhf` and the gate's `vDSP_vramp` cannot be matched bit for bit in portable C++, so the hashes will move. The loop may re-record a hash only after a test shows the new render of the same case is within -120 dB of the Swift pipeline's render (the Swift pass 3 / 4 path stays callable from tests until item 4 is done), and it names each re-recorded hash with its measured difference in the commit (my call: the user's bar is the -120 dB proof, the hashes are only tripwires).
- Determinism carries over: Tape's LCG seeds and reset re-seeding, Granular's grain randomness, and any other seeded randomness mirror Swift bit for bit (as `VoiceRng` does).
- `AudioThreadSafetyTests` stay at zero allocations, including across a type switch, bypass, reset and a stem export.
- CPU: the release `StreamingBenchmark` means do not rise (C++ should be faster); measured per item and noted in the commit.

### Apple routines the C++ cannot match (user decision, 2026-12-10)

Item 2 found that `vDSP_vramp` (the send gate's fade) cannot be reproduced bit for bit, and the PitchShift delay's input-dependent splice choice turns that last-bit difference into -70 dB. Research (other audio projects, games, SLEEF) backs the user's choice, option 1:

- **Swift first, then port.** Where the Swift reference calls an Apple routine whose arithmetic is undocumented (`vDSP_vramp`, `vvtanhf`, and any other found later), the loop replaces it in Swift with a plain, explicitly written loop, written identically in C++ (same literals, same operation order, clamps as explicit comparisons, no `min` / `max` on values that can be NaN, no libm call). Swift and C++ then match bit for bit.
- **Ramps use `start + Float(i) * step`**, never an accumulating `+= step` (no drift; vectorises without changing results).
- **Measure what that does to today's sound.** The step that swaps the Apple routine renders the affected cases before and after and records the peak difference. Within -120 dB: no action. Above it: the case goes on the batch hand-check list with the measured figure (for the gate: "PitchShift delay, toggle bypass and open / close the send"). The loop does not stop for it; the user listens before the merge. Re-recorded hashes follow the rule above, measured against the new Swift reference.
- **Each portable primitive gets its own test** (golden values), so a later Windows build can be checked against it; components with input-dependent decisions (the pitch shifter, Granular) are also tested alone on identical input.
- **tanh (item 4):** the common fast Pade tanh (JUCE / Surge) is off from true tanh by up to -80 dB, a real sound change. Prefer a self-written tanh accurate to about the last bit (own exp polynomial, cephes style); benchmark both; if only the fast one keeps the benchmark mean from rising, the soft clip goes to the hand-check list with its measured change.

## Shape (approach 2)

- **Settings:** each published config (track FX controls, delay and reverb configs, `MasterBusChain` config) becomes a flat C struct defined in `GroovyDSP.h`, written by Swift off the audio thread. The `[String: Double]` parameter dictionaries become fixed fields; UI-prepared payloads (PerBand's bank, the Euclidean layout, anything `prepare` builds today) become fixed-size arrays in the struct, still built off the audio thread. Full state, never a delta (the TripleBuffer rule).
- **Adoption:** C++ adopts the newest config at the same points Swift does today (track FX once per callback at the top of the block, delay / reverb once per block in `applyModulation`, master chain at the top of its `process`), so timing is unchanged. Effect `updateParams` work that ran at adoption runs in C++ at adoption.
- **Modulation:** LFO offsets for FX targets stay computed in Swift (`ModOffsetTable`) and are passed in per block, normalised, as the synth rows are today. The knob-space mapping (ranges and curves of `ModTarget.modulated`, `DelayDivision.modulatedMs`) moves to C++ tables, with a test pinning them to the Swift `ModTarget` values over each range (my call: a plugin needs the mapping in C++, and the pin keeps one source of truth in practice).
- **Calls:** one C++ call for pass 3 (all tracks' FX, honouring `sumMask` for stem exports) and one for pass 4 (sum, master chain, soft clip). Meter and modulation-monitor values the UI reads keep their current source and timing (builder: read them from C++ output where they are produced today).
- **Storage and fresh state (my call, builder check).** Keep today's ownership model: a type switch, a PerBand band-count change or a master-chain rebuild creates the new C++ effect instance off the audio thread (an unmarked setup function, its buffers zeroed and touched there), and the instance is handed over with the published config; the audio thread adopts it, and the old one is destroyed on the writer's side when its slot is next overwritten (the TripleBuffer release rule). No audio-thread clears of multi-megabyte buffers and no instance of every type per track: memory stays as today. Exports build their own instances, as `ExportSnapshot` does now. Buffer sizes follow the sample rate at creation (up to `gdsp::kMaxSampleRate`).
- The Swift callback keeps pass 1, the LFOs, the mix ramps and the recording tap.

## Items (order, user)

1. **Frame + CRUSH, STUTTER, the gate.** The C++ track-FX chain and its config structs, with CRUSH and STUTTER moved (on the tracks and the master lane's `masterFX`) and `FXSendGate` ready for delay and reverb; the filter (already C++) joins the chain.

Between items pass 3 is mixed (my call): the C++ call runs what has moved, then the Swift delay, reverb and gate run as today, then the Swift sum, until item 3 makes pass 3 one call and item 4 pass 4. Each item proves its own effects against Swift and the whole-app renders against the previous pipeline.
2. **Delays.** All delay types and the shared delay frame, BPM-locked delays and their resync.
3. **Reverbs.** All six.
4. **Master bus.** Summing, the chain, the oversampler, the soft clip; pass 4 in C++.

Each item: its own fidelity suite, the whole-app renders, zero allocations, the benchmark. No hand check unless a fidelity bar cannot be met (then `[?]`).

## Review (user)

Every code review in these items (plan review, task reviews, the whole-branch review) uses the **Fable** model.

## VST3 notes (user: note the changes VST3 will need)

Not built here; the record for the plugin project, so this work does not block it:

- **The core must stay portable.** `GroovyDSP` is plain C++20 with a C API and no Apple APIs today; keep it so (this design's anti-goal). The build needs a second build system (CMake) next to SwiftPM for Windows and for the VST3 SDK; nothing here should rely on SwiftPM-only behaviour (e.g. the `.cpp` auto-pickup is fine, but no generated headers).
- **The rest of the render callback is still Swift.** Pass 1 (the sequencer and triggers), the LFOs, the mix ramps, `PatternHandoff` / `TripleBuffer`, choke handling and the master clock live in Swift. AU on macOS can host Swift; a **Windows VST3 cannot**, so a later project must move the sequencer, the LFOs and the mix to C++ (the whole `sequencerRender` behind one C call). This project's struct-based configs are the model for that.
- **Settings from a host.** VST3 (and AU) automation writes parameters on the host's threads, sample-accurately. Approach 3 (a C++ parameter store with smoothing, mapped to host parameter ids) belongs to the plugin project; it fills the same structs this project defines.
- **Sample rate and block size come from the host** (44.1-192 kHz, variable block sizes, possibly 1-sample blocks). The C++ sizes for 96 kHz today (`kMaxSampleRate`); VST3 needs either 192 kHz storage or allocation at `setupProcessing` (allowed there, not in `process`). Block-rate modulation and adoption points must not assume block sizes (today's 4096 chunking stays the upper bound).
- **Euclidean delay tap grid at a literal 44100** (item 2, plan ruling 5). `EuclideanDelay.rebuildTaps` builds its tap grid at 44100 whatever the rate, and the C++ port (`DelayEuclidean.cpp`) mirrors it so the two stay bit identical; the unit itself renders at its creation rate. In the app the rate is always 44.1 kHz, so nothing is wrong today, but a host at any other rate would play the Euclidean taps at the wrong spacing. The plugin project fixes it (pass the unit's rate), by ear with the user, since it changes the sound at other rates. Also noted in `docs/engines/DELAY_EFFECTS.md`.
- **Pattern triggering by MIDI note** (project 3) arrives in the host's process call: the bank already switches on the audio thread (Multiple patterns, approach A); for VST3 that switch logic must be in C++ too.
- **State save / restore:** VST3 `getState` / `setState` need the preset (today `GroovyPreset`, Swift Codable JSON) reachable from C++, or the plugin keeps a Swift layer on macOS only. A plugin-project decision.
- **UI:** the SwiftUI interface does not exist on Windows; a VST3 build there needs its own UI (VSTGUI or another toolkit). Out of scope until the plugin project.
- **Float determinism on Windows.** Build with clang-cl or MSVC `/fp:precise` (Visual Studio 2022 or later, which no longer contracts to FMA by default) plus `#pragma fp_contract(off)`; never `-ffast-math` / `/fp:fast`. Run the portable-primitive golden tests on Windows before the VST3 work, grep `GroovyDSP` for remaining `std::` math calls (`tanh`, `exp`, `sin`, `pow`: libm results differ between platforms, coefficient maths included), and set FTZ / DAZ explicitly in the plugin's process call (hosts differ).
- **The reverbs call libm per sample, and some results depend on Darwin's code generation** (item 3). Spring's rotation, Modal's bandpass and item 2's Per-Band lowpass take sin and cos of one value in one block, which LLVM fuses into `__sincosf_stret` on Darwin, one ulp off separate `sinf` / `cosf` in about 1.3% of arguments; the C++ keeps the calls adjacent so clang fuses as Swift does, and a Windows build without that fusion differs. Granular's `pow(2.0, x)` is written `std::pow(2.0f, x)` so Darwin's optimiser makes the same `exp2f` rewrite on both sides. Diffusion and Plate truncate a per-sample `sinf` to an integer read offset, so a one-ulp libm difference can move a whole read (small risk: measured 0 differing offsets in 2M samples for Diffusion). Spring and Modal also run `tanhf` per sample, Granular `cosf`. Run golden tests for these on Windows before trusting the port there.
- **The C++ reverbs clamp the sample rate to 96 kHz** (item 3). `gdsp_reverb_create` runs the rate through `clampRate` (`Sources/GroovyDSP/Reverb.h`, the delays' rule: <= 0 is 44100, above `kMaxSampleRate` (96000) clamps), so every reverb's storage and coefficients are sized for at most 96 kHz and a 192 kHz host would get a reverb tuned for 96 kHz. Before the plugin, the reverbs need larger storage (or allocation at `setupProcessing`) and the clamp raised to the host's rate.
- **The master stages call libm per sample** (item 4). `tanhf` in Tape (the Langevin hysteresis, 2 per sample), Transformer (the guard, plus 2 above the flux knee), Valve (8 per sample, at the 4x oversampled rate) and Console (2 per sample per channel, plus 1 above the slew knee); `sinf` x4 in Tape (wow and flutter, four different arguments); `log10f` and `powf(10, x)` in Compressor and Limiter, which Darwin's optimiser may lower to `__exp10f` (the C++ writes `std::pow(10.0f, x)` so clang makes the same rewrite as swiftc); `exp2f` and `powf(x, 0.25)` per block in Valve (BIAS, TUBE). These stay libm on both sides (plan ruling 21): Swift's Float `tanh` calls Darwin's `tanhf`, as `std::tanh(float)` does, so on macOS they agree; on Windows they will not. Their biquad factories (Tape's head bump and high-passes, Transformer's high-pass and bandpass, Valve's high-passes, Console's AIR shelf) take sin and cos of one value adjacent in `SwiftBiquad.h`, which Darwin fuses into `__sincosf_stret`. Because the Tape / Transformer / Valve 20-30 Hz float32 high-passes turn a last-bit difference into about -80 dB, run golden tests for every master stage on Windows first.
- **Now portable: the soft clip and the oversampler taps** (item 4). The soft clip is a self-written cephes-style tanh (`PortableTanh.h`, `gdsp_soft_clip`: its own exp polynomial, constants as bit patterns, no libm), bit identical in Swift and C++ and golden-tested (`PortableTanhTests.portableTanhGolden`); the stems use it too. Valve's 43 halfband taps are a table of bit patterns (no `sinf` / `cosf` at build). Neither depends on the platform's libm.
- **The master units clamp the sample rate to 96 kHz** (item 4), with the reverbs' rule (`gdsp::master::clampRate`, `Master.h`): Tape's delay lines and every stage's coefficients are sized for at most 96 kHz. Before the plugin, the master stages need storage for 192 kHz (or allocation at `setupProcessing`) and the clamp raised, as the reverbs do.
- **Licensing:** the VST3 SDK is dual-licensed (GPLv3 or Steinberg's proprietary licence); decide before the plugin project starts.

## Constraints

- CLAUDE.md C++ rules: `-ffp-contract=off` (Swift never fuses, the ports mirror Swift's float arithmetic), no exceptions / RTTI, `[[clang::nonblocking]]` on audio-thread functions, setup functions unmarked.
- Swift float maths the ports must match: `vDSP` calls in the Swift FX (`vDSP_vclr`, `vDSP_mmov`, `vDSP_vsmul`, `vDSP_vsma`) are reproduced in plain loops with the same operation order; anything where vDSP's internal order cannot be matched bit for bit is replaced in Swift first (see "Apple routines the C++ cannot match").
- Order of the master chain is fixed (`Compressor -> Tape -> Transformer -> Valve -> Console Bus -> Limiter`).
- New `.cpp` files: `xcodegen generate` and commit the project.
- Docs: `docs/engines/TRACK_FX.md`, `DELAY_EFFECTS.md`, `REVERB_EFFECTS.md`, `MASTER_BUS_EFFECTS.md` say where each effect now runs; CLAUDE.md's pipeline and layer-rule paragraphs updated when passes 3 and 4 move; `docs/testing.md` lists the fidelity suites. No manual or release-note change (nothing users see), except a line if CPU drops noticeably.

## Left to the builder

- Struct layouts, C API names, how the Swift reference effects are kept callable from tests.
- File split in `Sources/GroovyDSP/`.
- Which settings each fidelity suite renders (at least the defaults, the extremes of each continuous control, every type and the discontinuities above).

# Track FX -- As-Built Reference

> **As-built sync: 2026-12-13 (delays, reverbs and pass 3 in C++, FX to C++
> items 2 and 3, 2026-12-10; pass 4 in C++, item 4, 2026-12-11; the Swift
> reference FX deleted, the C++ pinned by stored fixtures, post-migration
> clean-up A, 2026-12-13).**
> Describes the per-track FX chain (FILTER, CRUSH, STUTTER, DELAY, REVERB),
> the master FILTER / CRUSH / STUTTER, FX BYPASS, modulation and persistence
> as the code stands. CRUSH and STUTTER
> are documented in full here; FILTER, DELAY and REVERB have their own
> references and get a short summary.

The per-track FX live in these places:

- `Sources/GroovyDSP/TrackFX.h/.cpp` -- the C++ track-FX chain
  (`GDSPTrackFX`): one lane per track plus the master
  (`GDSP_FX_MASTER_LANE`), each running FILTER -> CRUSH -> STUTTER in place
  and, on the track lanes, the gated DELAY and the gated REVERB
  (`gdsp_fx_process_lane`); all of pass 3 in one call
  (`gdsp_fx_process_tracks`); the crush and stutter state, each track
  lane's delay and reverb send gates, the filter bank (one channel per
  lane) and the FX knob table pinned to `ModTarget` (typed per delay and
  reverb type: `gdsp_fx_knob_typed`).
- `Sources/GroovyDSP/Delay*.cpp`, `Reverb*.cpp`, `SendGate.h/.cpp` -- the
  C++ delay and reverb units and the send gate (DELAY_EFFECTS.md,
  REVERB_EFFECTS.md).
- `Sources/GroovyBox/Sequencer/TrackFXChain.swift` -- `TrackFXChain`, the
  Swift owner of the C++ chain (adopt, process, clear tails, test probes),
  `Sequencer/TrackDelay.swift` -- one `TrackDelay` per track lane
  (`TrackFXChain.delays`), which publishes the lane's delay config and
  send -- and `Sequencer/TrackReverb.swift` -- one `TrackReverb` per track
  lane (`TrackFXChain.reverbs`), the same for the reverb.
- `Sources/GroovyBox/Sequencer/TrackBuffers.swift` -- `TrackBuffers`, the
  per-track stereo accumulators (one allocation with C pointer tables,
  held by the engine and by each offline render), which pass 3 hands to C++
  in one call.
- `Sources/GroovyBox/Sequencer/FXState.swift` -- `FXControls` (the UI-owned
  controls, converted to the C struct `GDSPFXControls` by `.gdsp`), the
  UI-side controls carrier `FXState`, and `FXProcessor.filterParams`, the
  filter targets for priming (`FilterBank.primeTracks`: RING OUT, Play from
  a song row) and export (`ExportSnapshot`), read from the C seam
  `gdsp_fx_filter_targets`, the computation the audio runs every block, so
  a primed filter starts on the audio's own targets bit for bit (portable
  libm follow-up, R-1). No Swift renders any FX: the chain lives
  only in C++, pinned by stored fixtures (the `trackfx`, `sendgate`,
  `delay-lane`, `reverb-lane` and `pass3` families and the whole-app
  `engine` family; `docs/testing.md` "Stored C++ fixtures"). A change to how
  an effect sounds is made once, in C++, and re-records its fixtures with a
  reason.
- `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` -- the UI and preset
  state of every FX knob of one track (and of the master).

The UI is `Views/FX/FXPanel.swift` with the sections in
`Views/FX/TrackFXSections.swift` (FILTER, CRUSH, STUTTER), `DelaySection.swift`
and `ReverbSection.swift`.

---

## Order and routing

The render callback (`Sequencer/SequencerCallback.swift`) runs four passes
per block. Track FX are pass 3 (`renderBlock`, "Pass 3"): one C++ call,
`gdsp_fx_process_tracks` (`TrackFXChain.processTracks`), over the
`TrackBuffers` lanes. Right before it, every lane's `TrackDelay` and
`TrackReverb` adopt their newest config. The call clears the master
buffers, then for each track, in `Const.tracks` order:

```
streamed voices (gain + pan applied in the C++ voice pool, pass 2)
  -> FILTER   \
  -> CRUSH     |  C++ track FX lane t (gdsp_fx_process_lane)
  -> STUTTER   |
  -> DELAY     |  (C++ send gate + delay unit)
  -> REVERB   /   (C++ send gate + reverb unit)
  -> track peak (post-FX, max |x| in C++; the Swift glue writes the meters)
  -> summed into the master bus (unless the stem sumMask leaves it out)
```

- All five are serial inserts on the track's stereo buffer (its `TrackBuffers` lane).
  There are no aux sends; DELAY and REVERB mix wet and dry themselves (their
  MIX knob).
- Track gain and pan (and multi-stem pan spread) are applied when the voices
  render, so the FX chain is post-fader and post-pan.
- A muted or solo-silenced track triggers no new voices, but its FX keep
  running, so delay and reverb tails ring out.
- Offline export (`Export/OfflineRender.swift`) runs the same pipeline; a
  stem export keeps a track's post-FX audio in its buffer and leaves it out
  of the master sum (`sumMask`).

Pass 4 is one C++ call too, `gdsp_master_process`
(`MasterBusChain.processPass4`), over the master buffers (a one-lane
`TrackBuffers`): the master FILTER, CRUSH and STUTTER on the summed bus
(the chain's master lane, `TrackFXChain.masterLane`, through the same
`GDSPTrackFX` handle), then the master bus chain, then the portable `tanh`
soft clip at 0.98, the master peaks and the copy to the device buffers. See
[Master FX](#master-fx) and MASTER_BUS_EFFECTS.md.

---

## CRUSH -- Bit Crusher

Runs in C++ (`crush` in `GroovyDSP/TrackFX.cpp`), per sample, no
anti-aliasing: the aliasing is the sound. Pinned by the `trackfx` fixtures
(`TrackFXFixtureTests`); it was ported from the former Swift
`FXProcessor.applyCrush`.

| Param | Key | Range | Default | Notes |
|---|---|---|---|---|
| CRUSH (on / off) | `crushOn` | -- | off | Section pill; off skips the stage entirely |
| RATE | `crushRate` | 1-44, whole | 1 | Hold length in samples |
| BITS | `crushBits` | 1-16, whole | 16 | Quantiser resolution |

Ranges come from `ModTarget.knob` (`Models/ModTarget.swift`), which the
knob and the LFO halo share; the C++ knob table
(`gdsp_fx_knob`) mirrors it and a test pins the two together.

**Rate reduction (sample and hold).** A counter (`crushCounter`) advances
every sample; when it reaches RATE it resets and the stage latches the
current left and right input into `crushHoldL/R`. Every output sample is the
held value, so the effective sample rate is 44100 / RATE: RATE 1 updates
every sample, RATE 44 holds for 44 samples (about 1 kHz). The counter and
hold persist across blocks, so the hold grid runs continuously and does not
restart per buffer.

**Bit reduction.** The held value is quantised as
`round(x * 2^BITS) / 2^BITS`, a step of `2^-BITS`. Over the -1...+1 range
that is `2^(BITS+1)` steps, so BITS works like one bit more than its label.
There is no dither and no clipping in the stage.

- The stage is not bit-transparent when on at its defaults: RATE 1 with
  BITS 16 still rounds to a 1/65536 step. Switching CRUSH off is the true
  bypass.
- Switching on or off is a hard switch, with no crossfade.
- LFO and envelope routes on RATE or BITS move the knob in its normalised
  space once per block; both are stepped targets, so the result is rounded
  and floored at 1 (`gdsp_fx_modulated` in C++; `ModTarget.modulated` is the
  Swift model, for the display).

---

## STUTTER -- Step-Length Loop Repeat

Runs in C++ (`stutter` in `GroovyDSP/TrackFX.cpp`), per sample; pinned
by the `trackfx` fixtures (ported from the former Swift
`FXProcessor.applyStutter`).

| Param | Key | Range | Default | Notes |
|---|---|---|---|---|
| STUTTER (on / off) | `stutterOn` | -- | off | Section pill |
| LEN | `stutterLen` | 1-16 steps, whole | 4 | Shown as a fraction of 16 steps: 1/16, 1/8, 3/16 ... 1/1 |

LEN is the only knob. The loop length is
`LEN * stepSamples` samples, where `stepSamples` is the sequencer's
sixteenth-step length (so the loop tracks BPM), capped at the buffer
capacity of 4 s at the chain's sample rate (176 400 samples at 44.1 kHz,
the app's rate; the rate follows the FX units' shared `clampRate`, at most
192 kHz, where it is 768 000 samples; `gdsp_fx_stutter_capacity`, `Const.maxStutterSamples` in Swift: a
16-step loop at 60 BPM fits exactly; slower tempos are cut to 4 s).

**Capture and loop cycle.** Each track (and the master) has two
pre-allocated buffers (allocated and touched in `gdsp_fx_create`). The stage alternates
two phases of one loop length each:

1. **Capture.** The live input is copied into the buffer and passes through
   unchanged.
2. **Repeat.** The buffer is played back once in place of the live input.
   At both ends of the repeat a linear crossfade of up to 64 samples
   (clamped to half the loop) blends live into buffer at the start and
   buffer back into live at the end, which removes the click at the loop
   boundary on sustained material.

When the repeat ends the stage drops back into capture, so each slice of
audio is heard twice (live, then repeated) and sound or engine changes come
through within about two loop lengths instead of latching forever.

- The cycle is not aligned to the step grid: it starts from whichever
  sample the stage first processes after the capture was reset.
- Changing LEN resets the capture (`gdsp_fx_adopt_controls`, as the former
  Swift `FXState.applyControls` did); only the counters are cleared, the buffers are
  never reassigned, so the audio thread never reallocates.
- Switching STUTTER off freezes the cycle where it is (the stage returns
  early); switching it back on resumes from that point. Starting the
  transport does not reset it; New Session does (`clearFXTails`, which calls
  `gdsp_fx_clear_tails`).
- An LFO or envelope route on LEN changes the loop length once per block
  (stepped, rounded, at least 1) without resetting the capture, so a
  modulated LEN shortens or stretches the current phase.

---

## FILTER

The track and master filter runs in C++ (`Sources/GroovyDSP/Filter.cpp`,
wrapped by `Sequencer/FilterBank.swift`): a 7-channel stereo bank, one
channel per track plus the master. Models SVF, LADDER and SCREAM; types LP,
HP, BP, NOTCH; FREQ, RES, DRIVE and (LADDER / SCREAM) BASS knobs; SLOPE 12 /
24 dB; SCREAM VOICE CLIP / DIODE. Cutoff, resonance and drive ramp per
sample, and on / off, type and model changes crossfade, so it is the one
stage of the chain that switches without a click.

Defaults (`TrackFXUIState.swift:9-17`): off, SVF, LP, 1000 Hz, RES 2.0,
DRIVE 0, 12 dB, BASS 1, VOICE CLIP.

Full reference: [FILTERS.md](FILTERS.md).

## DELAY

Runs in C++, the last stage of the track's lane, behind its send gate. A
`TrackDelay` per track (`Sequencer/TrackDelay.swift`), type 0 (off) or one
of Euclidean, BBD, Per-Band, Pitch-Shift, Waveguide
(`ModTarget.delayTypeNames`). Choosing a type publishes a new C++ unit
(`DelayUnit`) at its default params through the delay's own triple buffer;
the audio thread adopts it right before the lane call (`TrackDelay.acquire`
-> `gdsp_fx_adopt_delay`), and the lane renders it after STUTTER. The
params travel as the C struct `GDSPDelayParams`. Euclidean, BBD and
Pitch-Shift can sync their time to BPM divisions; a BPM change re-syncs every
track (`SequencerEngine.setBPM`). The delays exist only in C++, pinned by
the `delay` and `delay-lane` fixtures.

Full reference: [DELAY_EFFECTS.md](DELAY_EFFECTS.md).

## REVERB

Runs in C++, the last stage of the track's lane, after the delay, behind
its own send gate. A `TrackReverb` per track (`Sequencer/TrackReverb.swift`),
type 0 (off) or one of FDN, Spring, Diffusion, Granular, Plate, Modal
(`ModTarget.reverbTypeNames`). Choosing a type publishes a new C++ unit
(`ReverbUnit`) through the reverb's own triple buffer; the audio thread
adopts it right before the pass-3 call (`TrackReverb.acquire` ->
`gdsp_fx_adopt_reverb`). The params travel as the C struct
`GDSPReverbParams`. The reverbs exist only in C++, pinned by the `reverb`
and `reverb-lane` fixtures.

Full reference: [REVERB_EFFECTS.md](REVERB_EFFECTS.md).

---

## BYPASS and the send gate

The FX panel's BYPASS button acts on the current view (`FXPanel.bypassScope`):

- **TRACK view:** bypasses every FX of the selected track (FILTER, CRUSH,
  STUTTER, DELAY, REVERB).
- **MASTER view:** bypasses the master FILTER, CRUSH and STUTTER only. The
  dynamics and analog stages keep their own per-stage bypass.

`SequencerEngine.setFXBypassed` records the
lane in `PatternView.fxBypassedTracks` or `masterFXBypassed` and re-pushes
the lane. Bypass never writes `TrackFXUIState`, so un-bypass restores every
setting exactly, and every push path goes through the same gate
(`isLaneBypassed`): FX panel knobs, Mixer pills, LFO-assign auto-enable, BPM
re-sync and loads cannot make a bypassed lane audible.

- **FILTER, CRUSH, STUTTER:** the setter publishes `FXState.bypassed()`:
  the three switched off, every other setting kept
  (filter model, slope, bass and voice included, so a LADDER or SCREAM
  filter does not engine-fade on un-bypass). The filter fades out over its
  usual on / off crossfade; crush and stutter switch off at once.
- **DELAY, REVERB:** the type and params stay; only the input send closes
  (`configure(..., sendOpen: false)`). The send is a gate in front of the
  effect (one each for the delay and the reverb in the C++ lane,
  `GroovyDSP/SendGate.cpp`, pinned by the `sendgate` fixtures and the
  golden ramps of `FXSendGatePortableRampTests`; the ramp and the dry
  add-back are plain loops, no
  `vDSP_vramp` / `vclip` / `vsmsa` / `vma`): output
  `E(g * x) + (1 - g) * x`, with g ramping linearly between 1 and 0 over
  5 ms (221 samples). A closed send feeds the effect silence, so the tail
  already in it rings out naturally while the dry signal passes at unity. An
  open, settled send does no work. Starting the transport snaps every send to
  its target (`settleFXSends`), so a bypass set while stopped is silent from
  the first block. Details: DELAY_EFFECTS.md and REVERB_EFFECTS.md, "Bypass
  send gate".

**Bypass look.** A bypassed lane shows light diagonal stripes and a small
balloon (`Views/BypassedLook.swift`): over the FX panel's bypassable group,
on the track's grid row, on its Mixer channel strip, and for the master on
the Mixer master strip and the MASTER button.

**Mixer pills.** The channel strip's FLT / CRSH / STUT / DLY / RVB badges
(`Views/Mixer/ChannelStrip.swift`) are a separate, per-effect switch: FLT,
CRSH and STUT toggle the section's on flag, DLY and RVB set the type to off
and remember the last one. Unlike BYPASS these change the saved settings.

---

## Master FX

The FX panel's MASTER view shows the same FILTER, CRUSH and STUTTER sections,
editing the master's own `TrackFXUIState` (key `PatternView.masterFXKey`,
`"__master"`; only its filter / crush / stutter fields are used). The master
has no DELAY or REVERB. Instead the MASTER view adds the master bus chain:
the dynamics panel and the TAPE, XFORM, VALVE and BUS analog sections.

How this relates to [MASTER_BUS_EFFECTS.md](MASTER_BUS_EFFECTS.md): the master
FILTER, CRUSH and STUTTER are not part of `MasterBusChain`. They run first in
pass 4's C++ call (`gdsp_master_process`), on the summed bus, through the
same C++ lane code as a track (the chain's master lane, filter channel
`FilterBank.masterChannel`), and their output feeds the chain
(Compressor -> Tape -> Transformer -> Valve -> Console Bus -> Limiter), then
the soft clip. MASTER_BUS_EFFECTS.md covers only the chain. A master STUTTER
therefore loops the whole pre-chain mix, and the compressor and limiter
always see its output.

- The master stages take no modulation: pass 4 calls the master lane
  without a modulation row or envelopes (and the lane ignores one if given), and the MASTER view hides the LFO
  halos. Entering LFO-assign mode switches the panel to the TRACK view.
- Master BYPASS gates only these three stages (`gatedMasterFX`).

---

## Modulation (LFO and envelope targets)

Every track FX knob is an LFO and trigger-envelope target (`ModTarget`,
`Models/ModTarget.swift`): FILTER FREQ / RES / DRIVE / BASS, CRUSH RATE /
BITS, STUTTER LEN, and the per-type DELAY and REVERB knobs. Offsets are added
in the knob's normalised space and clamped to the knob range; stepped
targets (RATE, BITS, LEN, delay divisions, Pitch-Shift SHIFT, Granular
PITCH) are rounded. The audio's knob law is the C++ table in `TrackFX.cpp`
(`gdsp_fx_modulated`, `gdsp_fx_modulated_typed`), on the portable double
log and pow (`portableLogD` / `portablePowD`, portable libm follow-up Task
6), so it gives the same bits on any IEEE-754 platform; `PortableKnob` in
the tests is its bit-exact mirror. Swift's `ModTarget.modulated`
(Foundation, within a float ulp) drives the display only for the curved
targets; the filter's prime and export targets come from the C seam
`gdsp_fx_filter_targets` (R-1).

- **Rate.** The LFOs are evaluated once per block (`accumulateLFOs`) into a
  `ModOffsetTable` row per track. Trigger envelopes add their block peak for
  the FX targets (`ModOffsetTable.addEnvelopeFX`). CRUSH and STUTTER (in the
  C++ lane, which takes the row as `GDSPFXBlock.modRow`), DELAY (the same
  row, mapped in C++ by the typed knob table) and REVERB (the same, its rows
  pinned to `ModTarget.knob(reverbType:)`) read that row once per block, so their modulation is block rate. Delay-line lengths (`lineLength` targets such as
  delay TIME) glide inside the effect, so a block-rate step does not click.
- **The filter is the exception.** Its four knobs go to the C++ bank as
  per-block targets that it ramps per sample, and envelope routes on the
  filter are followed per sub-block in C++ (the lane's envelope entry point,
  as `FilterBank.processEnv`), not
  through the block-rate row.
- Binding a knob of a switched-off FILTER, CRUSH or STUTTER section in
  assign mode switches that section on (`ModulationAssignState`); a delay or
  reverb type is never switched on by a binding. During assign mode the
  knobs of a switched-off section are shown dimmed so they can be bound.
- With no offset on a track the stages read their knobs unchanged (a zero
  offset leaves a knob as is, `gdsp_fx_modulated`).

---

## Lock-free control hand-off

The UI never writes audio-thread FX state directly.

- **Filter, crush, stutter.** `FXPanel` watches the shown track's
  `TrackFXUIState` and, when a field of the filter / crush / stutter group
  changes (`fxGroupEquals`), calls `SequencerEngine.setTrackFX`, which
  publishes the controls as a plain C struct (`GDSPFXControls`, Int fields
  clamped) into that track's `TripleBuffer<GDSPFXControls>`; the master has
  its own (`setMasterFX`). At the top of every `renderBlock`,
  `adoptFXControls` acquires the newest publish per lane and hands it to the
  C++ lane (`gdsp_fx_adopt_controls`), which leaves the crush hold and
  stutter buffers alone. `TripleBuffer` (`Sequencer/TripleBuffer.swift`) is a single-writer,
  single-reader triple buffer over one heap `GDSPAtomic`: neither side waits,
  the reader always takes the newest value, and nothing is allocated, locked
  or freed on the audio thread.
- **Delay.** Each `TrackDelay` holds its own `TripleBuffer` of
  `TrackDelay.Config` (`GDSPDelayParams`, the `DelayUnit` and Per-Band
  `DelayBank` it points at, the UI dictionary). `configure` (UI thread)
  publishes; the audio thread adopts once per block right before the lane
  call (`gdsp_fx_adopt_delay`, full state). A new unit or bank is created on
  the UI thread; the old one is released there too.
- **Reverb.** Each `TrackReverb` holds its own `TripleBuffer` of
  `TrackReverb.Config` (`GDSPReverbParams`, the `ReverbUnit` it points at,
  the UI dictionary). `configure` (UI thread) publishes; the audio thread
  adopts once per block right before the pass-3 call
  (`gdsp_fx_adopt_reverb`, full state). A new unit is created on the UI
  thread; the old one is released there too.
- **Send gate.** The bypass target is one atomic word (the float's bit
  pattern in a heap `GDSPAtomic`, one per gate in the C++ lane:
  `gdsp_fx_delay_set_send`, `gdsp_fx_reverb_set_send`), read once per
  block.
- **Off-screen tracks.** `FXPanel` only pushes for the track it shows. Loads,
  session restore and sound presets push every track through
  `applyTrackFX` / `applyAllTrackFX`.

---

## Persistence

`TrackFXUIState` (all FX knobs of one track, defaults at
`TrackFXUIState.swift:9-96`) is `Codable` and saved:

- in pattern presets and the last-session file (`GroovyPreset`, `.groovy`
  JSON): per track as `TrackPreset.fx`, and the master as
  `GroovyPreset.masterFX`;
- in sound presets as `SoundPreset.fx`.

Decoding is forgiving per field: a missing key keeps its default, unknown
keys are ignored, and every value is clamped to its control's range and
rounded where whole (`clampedToUIRanges`, `TrackFXUIState.swift:389`), so a
corrupt file cannot feed the DSP absurd values. A pattern without `fx` (from
before 2026-10-09) loads that track's FX at defaults; one without `masterFX`
(before 2026-10-17) loads the master all off.

Not saved:

- **Bypass.** Neither `fxBypassedTracks` nor `masterFXBypassed` is
  persisted; every load clears all bypass (`clearAllFXBypass`, called from
  `SessionPersistence.applyLoaded`).
- **Audio state.** Crush hold, stutter capture and delay / reverb tails.
- **Undo.** FX knob edits are not undo steps: the pattern history records
  rhythm and sound (engine and params), not `TrackFXUIState`.

---

## Files

| File | Role |
|---|---|
| `GroovyDSP/TrackFX.h/.cpp` | C++ track-FX chain: lanes, crush, stutter, knob table |
| `Sequencer/TrackFXChain.swift` | Swift owner of the C++ chain |
| `Sequencer/TrackDelay.swift` | Per-lane delay publish (`DelayUnit`, `DelayBank`, `GDSPDelayParams`), send |
| `GroovyDSP/Delay*.cpp`, `DelayCore.h` | C++ delay units |
| `DSP/DelayParams.swift` | `GDSPDelayParams(type:params:bank:)` |
| `Sequencer/TrackReverb.swift` | Per-lane reverb publish (`ReverbUnit`, `GDSPReverbParams`), send |
| `GroovyDSP/Reverb*.cpp` | C++ reverb units |
| `DSP/ReverbParams.swift` | `GDSPReverbParams(type:params:)` |
| `Sequencer/TrackBuffers.swift` | Per-track accumulators with C pointer tables (pass 3) |
| `Sequencer/FXState.swift` | `FXControls` (+ `.gdsp`); `FXState` (UI-side controls), `FXProcessor` filter targets |
| `Sequencer/SequencerCallback.swift` | Pass 3 (track FX, one `gdsp_fx_process_tracks` call) and pass 4 (master FX) |
| `Sequencer/SequencerEngine.swift` | Hand-offs, `adoptFXControls`, bypass gate, `clearFXTails` |
| `Sequencer/TrackFXUIState.swift` | UI and preset state, defaults, decoding clamp |
| `Sequencer/TripleBuffer.swift` | Lock-free UI -> audio hand-off |
| `Sequencer/FilterBank.swift`, `GroovyDSP/Filter.cpp` | Filter bank |
| `GroovyDSP/SendGate.h/.cpp` | C++ send gate, in each track lane in front of the delay and of the reverb |
| `Models/ModTarget.swift` | Knob ranges, modulation targets |
| `Views/FX/FXPanel.swift`, `Views/FX/TrackFXSections.swift` | FX panel, FILTER / CRUSH / STUTTER sections |
| `Views/BypassedLook.swift` | Bypass stripes and balloon |

CRUSH and STUTTER moved to C++ in FX to C++ item 1 (2026-12-09), with the
filter, in one lane per track. DELAY and its send gate followed in item 2
(2026-12-10), at the end of each track lane, bit identical to the Swift
reference it replaced. REVERB and its send gate followed in item 3 (2026-12-10), after
the delay in each lane, and pass 3 became one C++ call
(`gdsp_fx_process_tracks`: the lanes, the peaks and the master sum). Item 4
(2026-12-11) moved the master bus and pass 4 to C++ (`gdsp_master_process`).
Post-migration clean-up A (2026-12-13) deleted the Swift FX, which had been
on no live path since: each effect lives only in C++ and is pinned by its
fixture family (`trackfx`, `sendgate`, `delay`, `delay-lane`, `reverb`,
`reverb-lane`, `pass3`, `engine`; `docs/testing.md` "Stored C++
fixtures").

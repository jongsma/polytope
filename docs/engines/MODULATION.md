# Modulation -- As-Built Reference

> **As-built sync: 2026-11-07 (Polytope 0.9.1).** Written from the current
> source: `Sources/GroovyBox/DSP/LFO.swift`, `Models/TriggerEnvelope.swift`,
> `Models/ModTarget.swift`, `Models/ModSource.swift`,
> `Models/ModSourceStatus.swift`, `Models/ModulationAssignState.swift`,
> `Models/ModulationMonitorState.swift`, `Sequencer/SequencerCallback.swift`,
> `Sequencer/ModOffsetTable.swift`, the routing views in `Views/Routing/`, and
> the C++ side in `Sources/GroovyDSP/Envelope.h/.cpp`, `VoicePool.cpp` and
> `Filter.cpp`. Line numbers are as of this sync. Envelope followers (the
> third source kind of the original modulation plan, Slice F) are not built;
> they are planned for v0.10 (issue #1).

There are eight modulation sources, all global (not per track):

| Source | Count | Output | Runs |
|--------|-------|--------|------|
| LFO 1-4 | 4 (`SequencerEngine.lfos`) | -1...1, bipolar or unipolar per LFO | Swift, once per audio block |
| ENV 1-4 | 4 (`SequencerEngine.envelopes`) | 0...1, scaled by hit velocity | C++, per sample |

`ModSource` (`Models/ModSource.swift`) names a source as `.lfo(i)` or
`.env(i)`; its `title` is "LFO 1" ... "ENV 4", and `ModSource.all` lists
LFO 1-4 then ENV 1-4 (the routing window's sidebar order and the Option-drag
search order). Both kinds share one binding type (`LFOBinding`), one target
universe (`ModTarget` / `LFOTarget`) and one bindings list view
(`ModBindingList`). Modulation edits are not pattern undo steps.

---

## Sources

### 1. LFOs

**Technique:** a phase accumulator per LFO, evaluated once per audio block by
`LFO.tick` (`DSP/LFO.swift:420`). The shape is read by `LFOShape.output`
(`LFO.swift:28`), the one evaluator shared by the audio thread and the panel
preview (`LFOPreview`), so the drawing cannot drift from the sound.

**Shapes** (`LFOShape`, `LFO.swift:9`), bipolar at phase `p` in 0..<1:

| Shape | Label | Output |
|-------|-------|--------|
| `sine` | Sine | `sin(2 pi p)` |
| `triangle` | Triangle | `4 abs(p - 0.5) - 1` |
| `saw` | Saw | `2p - 1` |
| `square` | Square | -1 below p = 0.5, else +1 |
| `sampleHold` | S&H | a held uniform draw in -1...1 |

S&H draws a new value when the read phase wraps, or when one block advances a
whole cycle or more (`LFO.tick`). The draws come from an in-process seeded
`SplitMix64` (`LFO.sampleHoldDraw`, the `VoiceRng.bipolar` mapping), never the
system generator, which may enter the kernel on the audio thread. Each Play
draws a fresh non-zero seed per LFO on the UI thread
(`SequencerEngine.prepareTransport`) and publishes it in `LFOConfig.sampleHoldSeed`;
`tick` adopts a changed seed with a first held level, so block 1 of a play
starts on a fresh level (not the previous play's last one) and every play
draws new levels. Seed 0 means never seeded: no adoption draw. The seed is not
persisted; New Session resets it to 0.

**Rate** (`LFORateMode`, `LFO.swift:42`):

- **Free:** `rateHz`. The RATE knob is log-mapped over 0.05...20 Hz with
  1 Hz at the middle (`Views/Routing/LFORateMapping.swift`). The phase
  advances by `rateHz x frames / sampleRate` per block.
- **Sync** (the SYNC chip): one of eight straight divisions, `LFODivision`
  (`LFO.swift:48`): 4 bars, 2 bars, 1 bar, 1/2, 1/4, 1/8, 1/16, 1/32
  (`cyclesPerBeat` 1/16 ... 8, 4/4 assumed). The RATE knob becomes an
  eight-detent knob, and each mode keeps its own value. A synced LFO does not
  accumulate: its phase is derived from the sequencer's step grid,
  `phase = frac(gridSteps x cyclesPerBeat / 4)`, where `gridSteps` is
  `SequencerPosition.gridSteps(afterFrames:)` at the end of the block
  (`LFO.swift:430-441`). It therefore stays locked to the rounded step grid
  and cannot drift against the beat. Without a grid (nil) it falls back to
  accumulating from the exact BPM. Triplet and dotted divisions are not
  built.

**Phase** (PHASE knob, 0...1, `phaseOffset`): shifts the read position only;
the running `phase` keeps advancing, so an edit never snaps the counter
(`LFO.swift:446-449`).

**Polarity** (`LFOPolarity`, `LFO.swift:160`; picker BI / UNI), per LFO.
A binding's contribution in normalised knob space is:

- BI (bipolar): `output x amount`, so the knob swings knob - |a| ... knob + |a|.
- UNI (unipolar): `(output + 1) / 2 x amount`, so it moves from the knob
  towards knob + a (a negative amount moves down).

**Enabled switch.** `LFO.enabled` defaults to false (`LFO.swift:338`). The LFO
panel shows it as a pill reading ON or OFF (`ModSourceStatus.switchLabel`,
`LFODetailView`), tooltip "LFO is on: click to switch it off" / "LFO is off:
click to switch it on". `tick` advances the phase even while the LFO is off,
so switching on does not restart the cycle; the gate is at the apply site
(`accumulateLFOs`, `SequencerCallback.swift:62`). The first binding of an
LFO that is off switches it on (see "Assign mode").

**Threading.** The user-facing fields are `@Observable`; every write publishes
the whole `LFOConfig` (enabled, rate, shape, mode, division, phase offset,
polarity and the flattened routes) through a `TripleBuffer`
(`LFO.runtime`), and `LFO.batch` makes a group of writes one publish. `tick`
adopts the newest config and reads it in place; the audio thread never reads
an observed field. `phase`, `sampleHoldValue`, `lastGridCycles` and the S&H
generator state (`sampleHoldRng`, `appliedSampleHoldSeed`) are written by the
audio thread and are `@ObservationIgnored`.

### 2. Trigger envelopes (ENV 1-4)

**Technique:** four ADSR-plus-GATE envelopes in the C++ voice pool's handle
(`EnvBank`, `Envelope.h:149`), started by hits and filled into one per-sample
level buffer each per block (`gdsp_env_process`). The Swift model
(`TriggerEnvelope`, `Models/TriggerEnvelope.swift`) is UI-thread only: every
write calls `publish()`, which publishes the four plain `GDSPEnvConfig`s to
the C++ bank through a seqlock (`SequencerEngine.publishEnvelopes` ->
`gdsp_publish_envelopes`). The audio thread adopts the newest configs at the
top of the next `gdsp_env_process` and never touches the Swift class.

**Controls** (`EnvelopeKnobs`, `Views/Routing/EnvelopeDetailView.swift`), in
display order:

| Control | Field | Range | Default | Knob law / readout |
|---------|-------|-------|---------|--------------------|
| ATTACK CURVE | `curve` | -1...1 | 0 | linear; SLOW at -1, LIN at 0, FAST at 1, else signed |
| ATTACK | `attackMs` | 0...2000 ms | 0 | curve 3 (fine at the short end) |
| DECAY | `decayMs` | 1...4000 ms | 200 | exponential |
| SUSTAIN | `sustain` | 0...1 | 0 | linear, shown as % |
| RELEASE | `releaseMs` | 1...4000 ms | 100 | exponential |
| GATE | `gateSteps` | 1...16 steps | 1 | one detent per step |

Every field clamps on write, and a non-finite value falls back to the default
(the property observers in `TriggerEnvelope.swift`). The panel also draws the shape
(`EnvelopeShapeView`, from the setup-only `gdsp_env_render_shape`).

**The law** (`EnvState`, `Envelope.h:24-119`). Times convert to samples as
`round(ms x sr / 1000)`; decay and release are at least one sample.

- **Attack:** from the level before the trigger `L0` to the peak `P`
  over `Na` samples: `L0 + (P - L0) x (t + c t (1 - t))`, `t = k / Na`. At
  c = -1 this is `t^2` (slow), at 0 linear, at +1 `1 - (1 - t)^2` (fast). At
  ATTACK 0 the level jumps to the peak on the trigger sample.
- **Decay:** exponential towards the sustain target `S x P`,
  `level = S P + (level - S P) x kd`, `kd = 0.001^(1 / Nd)`, snapped exactly
  to the target after `Nd` samples.
- **Sustain:** holds `S x P` until GATE.
- **GATE:** `gateSteps x` the step length at the hit, counted from the trigger
  sample. When it ends, the envelope releases from wherever it is, even
  mid-attack or mid-decay.
- **Release:** `level x kr`, `kr = 0.001^(1 / Nr)`, snapped to exactly 0
  after `Nr` samples, then idle.
- The factors are computed in C++ (`Envelope.h`) as `exp(log(0.001) / N)`
  with the portable double exp (`portableExpD`) and `log(0.001)` a
  bit-pattern literal of the Darwin value (`kLog0001`, pinned by
  `PortableLiteralTests`), so they give the same bits on any IEEE-754
  platform (portable libm follow-up, Task 6).

**Latched stages.** Every value an envelope uses (peak, sustain, curve, the
three times and the gate) is latched at its trigger, and each stage counts
down and snaps to its end value, so a running envelope always ends. An edit
applies from the next trigger (`EnvelopeCoreTests` "an edit mid-decay leaves
the running envelope on its latched values").

**Retrigger from level.** A new trigger restarts the attack from the current
level (`from = level`, `Envelope.h:63`), so a retrigger never steps.

**Velocity scaling.** The peak is the hit's velocity, clamped to 0...1, and
the sustain target is `sustain x peak` (`Envelope.h:46-50`): a soft hit gives
a smaller envelope, not a shorter one.

**FIRES ON** (`EnvelopeTriggerSource`; the row and menu `FIRES ON`, formerly
TRIGGER; `EnvelopeTriggerText`, `Views/Routing/EnvelopeSidebarRow.swift`):

- **None** (`.none`, default): no new triggers; a running envelope finishes
  its release.
- **A track** (`.track(t)`): every hit of that track, once per hit step (a
  two-stem track fires once).
- **Custom hits** (`.selectedHits`; menu item "Custom hits..."): a stored set
  of (pattern, track, step) hits on any tracks, picked on the grid (see "Hit
  picking"). Each hit belongs to the pattern it was picked in and fires only
  while that pattern plays; the grid, the tag, the mini-lane markers, the
  hit counts and the summaries show the selected pattern's hits only.
  A stored step that is not a hit, or lies past the track's length, fires
  nothing. The selection is kept when the source changes.

`isActive` (and `ModSourceStatus.canFire`) is true for a track, or for custom
hits with a non-empty selection. The sidebar status reads "no trigger", the
track's name, or "Custom: Hihat, Open"; the summary under FIRES ON reads
"Custom hits: Hihat (1), Open (1)", "Custom hits: none picked" (nothing stored in any pattern) or "Custom hits: none in this pattern" (hits stored, but none in the selected pattern); the sidebar likewise reads "Custom: none" or "Custom: none here".

**C++ step mask.** `TriggerEnvelope.gdspConfig()` (in `TriggerEnvelope.swift`)
sends `trigger` (the track, or -1) and, for custom hits, trigger -1 plus one
64-bit step mask per pattern and track (bit s of `stepMask[p][t]`,
`GDSP_PATTERNS` = 16, ABI 14). The bank fires an envelope on a
`GDSP_EVENT_ENV` event whose track matches `trigger`, or whose step
(`noteIndex`) is set in that track's mask of the event's pattern (`stemB`,
the playing pattern after any switch at that step, clamped to 0...15).
`StreamingVoices.publishEnvelopes` also stores a trigger-track mask (any
envelope's track, or any track with a non-zero step mask) in a heap atomic;
pass 1 queues ENV events only for those tracks.

**Muted tracks still fire.** Pass 1 queues the ENV event before the
audibility check (`SequencerCallback.swift:402-410`), so a muted or
solo-silenced track still fires its envelopes, whether or not its engine
streams. The event carries the hit's grooved sample offset, its velocity and
the step length (for GATE), and goes through the same queue as the voice
triggers, so a hit deferred to a later block fires on its exact sample.

**First binding sets the trigger.** When an envelope with FIRES ON None gets
its first binding, FIRES ON becomes the bound knob's track
(`ModSourceStatus.switchOnForFirstBinding`, `ModSourceStatus.swift:63`). An
envelope already on a track or on custom hits keeps its source, and a later
binding never changes it.

**Trigger tags.** A track that fires envelopes shows a tag on its row header
(`EnvelopeTriggerTag`, "E1 E3" for ENV 1 and 3, "E1•" for custom hits), with a tooltip listing them;
clicking it opens the routing window on that envelope. Grid steps that are an
envelope's custom hits carry a marker in the mini step lane
(`MiniLaneEnvelopeDots`).

---

## Bindings

**Model** (`LFOBinding`, `LFO.swift:181`): an id, a target, a signed
`amount` and an `enabled` flag. Both source kinds use it.

- **Cap:** 4 bindings per source (`LFO.maxBindings`,
  `TriggerEnvelope.maxBindings`). The list heading reads "MODULATES n/4"
  (`LFOBindingRowText.heading`).
- **Amount:** -1...+1 in the target knob's normalised space, clamped on
  write and decode. A new binding gets 0.15 (`LFOBinding.defaultAmount`).
  For an envelope (unipolar 0...1) a positive amount moves the knob up on
  each hit, a negative one down.
- **Mute:** the row's on/off switch sets `enabled`. A muted binding adds no
  modulation (live or export) and no halo reach, but still counts as bound
  and towards the cap; muting keeps the amount. Files from before 2026-10-17
  (no `enabled` key) load on.
- **Not firing:** while a source cannot fire (LFO off, envelope without a
  trigger) the bindings list shows a pink hint ("LFO is off", "No trigger:
  this envelope never fires") and dims the rows to 0.45; they stay editable
  (`ModBindingList`, `ModSourceStatus.dimsBindings`). The sidebar status
  turns pink in the same case.

**Target universe.** `LFOTarget` (`LFO.swift:96`) is a track index, a
`ModTarget` kind and, for Sound targets, a param key.

- `ModTarget` (`Models/ModTarget.swift`) has 49 cases in seven groups:
  filter (FREQ, RES, DRIVE, BASS), crush, stutter, delay (every delay type's
  knobs), reverb (every reverb type's knobs), mix (`gain`, `pan`,
  `panSpread`) and `synth`. Raw values are persisted, so a case is never
  renamed; the first four keep indices 0...3. Each target has a knob range and
  curve (`ModKnob`); an offset is added in that knob's normalised space and
  clamped: `denormalise(normalise(base) + offset)`, rounded for stepped
  targets (`ModTarget.modulated`, `ModTarget.swift:333`). A delay or reverb
  target of a type that is not selected is inactive until it is. The delays
  and reverbs run in C++ and apply their offsets there: the knob laws are
  the C++ typed table (`gdsp_fx_knob_typed` / `gdsp_fx_modulated_typed` per
  delay and reverb type, `gdsp_delay_modulated_ms` for synced divisions, in
  `GroovyDSP/TrackFX.cpp` and `Delay.cpp`). The C++ knob law takes the
  portable double log and pow (`portableLogD` / `portablePowD`, portable
  libm follow-up Task 6), as does the envelope's filter-target law
  (`Envelope.h` `knobValue`), so it gives the same bits on any IEEE-754
  platform; the tests' `PortableKnob` (`Tests/GroovyBoxTests/Support`) is
  its bit-exact Swift mirror, and Swift's `ModTarget.modulated`
  (Foundation) is within a float ulp of it. The delay rows are pinned to
  `PortableKnob` bit for bit (and within a float ulp of `ModTarget` and
  `DelayDivision`) by `DelayFixtureTests`; the
  reverb rows (the `GDSP_MODTARGET_RV_*` indices, and `rvTone` 0...1 on
  Spring but 20...4000 Hz on Modal, `rvSize` per type, `rvPitch` stepped)
  to `ModTarget.knob(reverbType:)` and (through `PortableKnob`)
  `modulated(_:by:reverbType:)` by
  `ReverbFixtureTests` (`reverbModTargetIndicesPinned`,
  `typedKnobTableMatchesModTargetReverb`, `typedModulatedMatchesSwiftReverb`).
  The Swift `ModTarget` stays the source the UI and the halo read; for the
  curved targets its `modulated` feeds no audio or prime path (the filter's
  prime and export targets come from the C seam `gdsp_fx_filter_targets`,
  plan R-1), and the linear mix targets use it on the audio thread with no
  libm. The
  delays and reverbs exist only in C++ (no Swift reference renders them);
  how their offsets sound is pinned by the `delay`, `delay-lane`, `reverb`
  and `reverb-lane` fixture families (`docs/testing.md` "Stored C++
  fixtures").
- **Synth slots.** A `.synth` target names a param key of the track's
  streamed engine. `SequencerEngine.resolveSynthSlots()` (main thread)
  resolves it to `synthSlot` (the GroovyDSP slot index, -1 when the engine
  lacks the key) and `synthEngine` (the `GDSP_ENGINE_*` id it was resolved
  for). Both are transient: not saved, not part of equality, so a binding
  keeps its identity across engine switches. The offset row is tagged with
  that engine, and the voice pool applies it only to voices of that engine
  (B2 ruling J), so a slot index never lands on another engine's slot during
  a switch. An unresolved binding is shown "(Sound) (inactive)" and does
  nothing. Param keys are not unique across engines, so migrations are
  engine-aware (`ParamMigration.migrateBindings`).
- Structural params (counts, menus) are not targets (`SlotInfo.target`).

**Editing the amount.**

- In the bindings list: the amount slider per row.
- **Option-drag** on a bound knob outside assign mode edits the amount of a
  binding instead of the knob (`ModAmountEdit`, `Models/KnobDrag.swift:48`):
  the lowest-numbered LFO that drives the target, else the lowest-numbered
  envelope (`ModSource.all` order), and that source's first binding to it.
  Only `amount` changes (not `enabled`), in one publish. Option is read once,
  at drag start; an Option-drag on an unbound knob moves the knob.
- In assign mode, a drag on a knob sets the assigning source's amount (see
  below).

**The halo** (`KnobView`, `ModulationLookup.haloStyle`,
`Models/ModulationMonitorState.swift`). Each bound knob asks
`modulationLookup` for its live offset, whether it is bound, its reach and
whether any of its sources can fire:

- **none:** no binding, no halo.
- **live:** at least one binding is on a source that can fire. A bright arc
  runs from the knob's position to the modulated value, with a dot at the
  knob, over a faint band showing the reach below and above the knob. Reach
  (`ModulationLookup.reach`) sums switched-on bindings: a bipolar LFO adds
  |amount| both ways, a unipolar LFO or an envelope adds the amount on its
  sign's side; an envelope counts only while it has a trigger. Opacity is
  0.85 with reach and 0.40 without (amount 0, all muted), based on reach,
  not the live offset, so a resting unipolar LFO does not blink.
- **inactive:** bound, but only to sources that cannot fire: a static,
  faint dashed ring over the knob's travel, no arc, band or dot
  (`KnobView.swift:284`).

**Held peak.** The halo is polled at 30 Hz, so a short envelope could fall
between two frames. The monitor therefore shows every envelope route's held
peak: a new block peak at or above the held one takes over and holds for
`sr / 30` samples (1/30 s), then follows the block peak down
(`Envelope.cpp:125-137`). `ModulationMonitorState.addEnvelopes` adds `amount x
held peak` for synth, filter and FX routes on top of the LFO-only table each
block (a synth route only while its track still plays the engine it was
resolved for).

---

## Assign mode

`ModulationAssignState` (`Models/ModulationAssignState.swift`) holds
`assigning: ModSource?`. "+ Add binding" on an LFO or an envelope begins it
(`begin(_:)`, which also ends hit picking); the list then says "Click a knob
or a mixer control with a green ring in the main window", with Cancel. Assignable
knobs show a green ring, and a knob the assigning source already drives
shows its "LFO n" / "ENV n" tag. Closing the editor ends assign mode.

- **Click** on a knob: binds it with amount 0.15 and leaves assign mode
  (`commit`). A knob the source already drives, or a source at the cap,
  binds nothing.
- **Drag** on a knob: binds it on first use (under the cap) with the dragged
  amount, or edits the existing binding's amount and switches a muted one
  back on; assign mode ends when the drag ends. A jittery drag on an unbound
  knob counts as a click.
- Every new binding goes through `bind` (`ModulationAssignState.swift:171`):
  in one `modBatch` it appends the binding, resolves synth slots and, for the
  source's first binding only, switches the source on
  (`ModSourceStatus.switchOnForFirstBinding`: an LFO that is off turns on; an
  envelope on None gets the knob's track as FIRES ON). A source the user
  switched off after binding stays off. Then the target's section is switched
  on if it was bypassed (filter, crush, stutter; never a delay or reverb type,
  mix or Sound).

**Envelope assign mode and the grid.** While an envelope is assigning, the
grid keeps its trigger cells lit: every hit of the FIRES ON track within its
length, or the picked custom hits that are hits (`AssignTriggerCells`). Those
cells stay clickable: a click on one keeps assign mode, does not toggle the
step, and opens that track's SOUND tab (`clickTriggerCell`), so the next
click can bind one of its Sound knobs. Other cells do nothing in assign mode.

---

## Hit picking (custom hits)

Choosing "Custom hits..." in FIRES ON sets the source and opens the
hit-picking overlay for that envelope (`EnvelopeDetailView.chooseSelectedHits`,
`ModulationAssignState.beginHitPicking`), opening the main window if needed.
Clicking the custom-hits summary reopens it.

- A banner at the top of the main window (`Views/HitPickerBanner.swift`)
  reads "Click a step that is on to make it trigger ENV n", the number
  selected, "Esc or Done" and a Done button.
- A press and release in the same grid cell toggles that hit
  (`SequencerEngine.toggleSelectedHit`); drags paint nothing. Adding needs a
  hit within the track's length; removing always works. A refused click
  bumps `refusedHitClicks`, and the banner's prompt flashes white and shakes
  (the flash only under Reduce Motion).
- Picking and assign mode exclude each other. Picking ends on Done, Escape,
  New Session, a preset load, or when the envelope leaves custom hits
  (`publishEnvelopes`).
- Toggling hits is not a pattern undo step; it marks the session edited.

---

## Timing: where each target is applied

Per audio block (`sequencerRenderChunk`, `SequencerCallback.swift:343-444`, starting at :317):

1. **LFO pass** (before pass 1): `accumulateLFOs` zeroes the
   `ModOffsetTable`, ticks every LFO once for the whole block and adds each
   switched-on, non-zero route of each enabled LFO: FX and mix targets into
   the track's FX row, synth targets into its synth row tagged with the
   engine. LFOs are block rate: one value per block.
2. **Pass 1** queues voice triggers and ENV events at their sample offsets.
3. **Envelopes** (`streaming.prepareBlock` -> `gdsp_env_process`): the bank
   adopts any new configs, renders each envelope's level for every sample of
   the block (`Envelope.cpp:96-123`), records the block peak and the held
   peak, and builds the block's live routes: only envelopes non-zero in this
   block route anything.
4. **Halo snapshot:** `modMonitor.publish(from:)` copies the LFO-only table,
   then `addEnvelopes` adds the held peaks. Then
   `modTable.addEnvelopeFX` adds `amount x block peak` of every envelope FX
   route that is not a filter target.
5. **Mix ramps** (`computeMixRamps`): `gain`, `pan`, `panSpread` ramp
   linearly per sample from the previous block's values to this block's, and
   take one more block to glide back to rest when modulation stops.
6. **Voices** (`gdsp_render`) and then **pass 3** (FX).

| Target | Source | How it is applied |
|--------|--------|-------------------|
| Synth slot (continuous) | LFO | Block value; the voice's per-sample `Smoother` ramps to it |
| Synth slot (continuous) | ENV | Per sub-block (below) |
| Synth slot read at trigger | LFO, ENV | The value at the hit: the block's LFO offset plus the envelope level at the hit's own sample (`VoicePool.cpp:102-114`) |
| Track filter FREQ / RES / DRIVE / BASS | LFO | Block target; the C++ filter ramps from the last block's targets across the block |
| Track filter FREQ / RES / DRIVE / BASS | ENV | Per sub-block (below) |
| Delay, reverb, crush, stutter targets | LFO | Block value (delays and reverbs slew their reads; crush, stutter, delay and reverb take the row in the C++ lane) |
| Delay, reverb, crush, stutter targets | ENV | `amount x` the envelope's block peak, added to the LFO offset |
| LEVEL, PAN, SPREAD (mix) | LFO, ENV | In the per-sample mix ramp; ENV as `amount x` block peak |

**Sub-blocks** (`GDSP_ENV_SUBBLOCK = 32`, `include/GroovyDSP.h:239`; `EnvBank::nextCut`, `Envelope.h:224`). While a non-zero
envelope routes to a voice's engine on its track (`routesVoice`) or to the
track's filter (`routesFilter`), that voice or filter renders the block in
sub-blocks of at most 32 samples, also cut at every envelope trigger offset
in the block (`EnvBank::nextCut`), so a sub-block starts on each trigger.

- **Voices** (`VoicePool.cpp:218-300`): a routed slot takes the knob value
  plus its LFO offset plus `amount x` the envelope level at the sub-block's
  last sample, through the slot's knob law; the voice's `Smoother` ramps
  between sub-blocks. The block's own change (an LFO or a knob move) is
  interpolated across the sub-blocks from the previous block's values, so an
  LFO still ramps over the whole block, exactly as on the single-call path:
  unrouted slots in the value space the Smoother ramps in, routed slots in
  offset space under the envelope. A routed Tune slot is converted to Hz per
  sub-block.
- **Filter** (`gdsp_filter_process_env`, `Filter.cpp:602`): a routed target
  is the knob position (base knob plus LFO offset, normalised) plus the
  envelope offset at the sub-block's last sample, through the target's knob
  law (`kFilterLaws`, FREQ exponential 20...20000 Hz, RES 0.5...20, DRIVE and
  BASS 0...1). Unrouted targets interpolate the block's change across the
  sub-blocks (FREQ in log Hz). Without a non-zero envelope, or for a call
  longer than the envelope block, it is one plain `gdsp_filter_process` call,
  bit for bit.
- A synth route applies only while the track plays the engine it was
  resolved for, so a route for another engine leaves a ringing old-engine
  voice alone.

LFO and envelope offsets on the same target add.

**Song start.** Play in SONG mode from a row past row 00
(`SequencerEngine.placeSongStart`, callback stopped) places the clock at the
row's song position, `s` steps, and primes modulation to what a play from
row 00 would carry there. Synced LFOs are primed by
`LFO.primeSyncedStart(gridSteps: s)`: phase `frac(c)` with `c = s x
cyclesPerBeat / 4`, and the S&H generator reseeded with the play's seed and
drawn `1 + floor(c + frac(phaseOffset))` times (the S&H shape; other shapes
draw once). The mix ramps and track filters are primed to the modulated
values of a block ending at `s` (taken on `exportCopy()` copies). Free LFOs
are untouched: they run on from where they are. A track with the filter on
matches a play from row 00 to about 1e-5 (the filter's -120 dBFS dither),
not bit for bit. Delay, reverb and envelope routes start from rest.

---

## Persistence and New Session

**Saved** (`.groovy` presets and the last-session file, `GroovyPreset`):

- `lfos`: per LFO `enabled`, `rateHz`, `shape`, `bindings`, `rateMode`,
  `division`, `phaseOffset`, `polarity` (`LFOPersistedConfig`). The last four
  are optional and default to free, 1/4, 0 and bipolar for older files. A
  file without `lfos` keeps the current LFOs.
- `envelopes`: per envelope `trigger`, the six controls, `bindings`, and for
  custom hits `triggerHits: true` and `hits` (sorted by pattern, track, step;
  a hit's `pattern` is written only when not 0 and read as 0 when missing),
  written only when used
  so other envelopes encode as before (`EnvelopePersistedConfig`). A file
  without `envelopes` (before 2026-11-04) loads all four off, unlike `lfos`.
  A binding with an unknown target is dropped; an off-grid hit entry is
  dropped.
- Bindings save id, target (track, kind, param), amount and enabled; synth
  slots are re-resolved on load.

**Load** (`SessionPersistence.applyLFOs` / `applyEnvelopes`,
`Models/SessionPersistence.swift:77-105`): one publish per LFO and one for
the envelope bank, with synth slots resolved inside the batch, so the audio
thread never plays half a load. Old pitch keys are migrated per engine before
resolving; pre-2026-10-17 filter FREQ amounts are converted to the
exponential knob law.

**New Session** (`SequencerEngine.newSession`):
cancels assign mode, loads `GroovyPreset.blank` (default LFOs: off, 1 Hz,
sine, no bindings; four envelopes off), ends hit picking, and resets each
LFO's running phase, S&H value, S&H generator and seed (0) and grid count to
a fresh `LFO()`'s, as at a blank launch.

---

## Export parity

`OfflineRender` renders exports through the same `sequencerRender` passes, so
LFOs, envelopes and mix ramps follow the live code path:

- **LFOs:** the export snapshot copies the LFOs; synced LFOs restart at
  phase 0 on the grid, free LFOs start at their live phase
  (`ExportSnapshotTests`). For RING OUT, block 0's LFO offsets are computed
  on copies first, so a FREQ LFO does not ramp from the unmodulated knob over
  the first block (`OfflineRender.blockZeroModulation`).
- **S&H:** the copy carries the play's S&H seed and replays its draws from
  its start: with a non-zero seed its first tick replaces the copied held
  value with the seed's first draw, free LFOs included. So an export of a
  play started at bar 1 plays the same levels as that playback
  (`OfflineRenderTests.sampleHoldExportMatchesPlayback`, run on fixed seeds;
  only its "a new Play draws a new seed" check uses Play's random one). LOOP
  rewinds every LFO's S&H at each pass (`LFO.rewindSampleHold`), so every pass,
  the recorded one included, plays bar 1's draws and the warm-up settles: a
  LOOP file's S&H levels are playback's first pass, not its second. An export
  before any Play (seed 0) keeps the copied held value and draws from seed 0.
- **Envelopes:** the snapshot carries the published configs (dry exports
  too); the offline voice pool adopts them before the first block. A track
  filter an envelope moves is armed to prime on its first sub-block, with no
  ramp (`OfflineRender.envelopeFilterTracks`, `gdsp_filter_arm_prime`).
- **Checks:** RING OUT's first 16 steps equal the live render; LOOP is
  within the steady-state tolerance of playback's second pass; a stem equals
  the live track (`EnvelopeExportTests`, `OfflineRenderTests`,
  `SyncedLFOGridTests`). A muted binding exports like no binding
  (`LFOBindingMuteTests`).

---

## Tests

`LFOTests`, `LFOAmountPolarityTests`, `LFOPreviewTests`, `SyncedLFOGridTests`,
`LFORateMappingTests`, `LFOBindingMuteTests`, `ModTargetTests`,
`SynthTargetTests`, `ModOffsetTableTests`, `TriggerEnvelopeModelTests`,
`EnvelopeCoreTests`, `EnvelopeTriggerTests`, `EnvelopeModulationTests`,
`EnvelopeFXTargetTests`, `EnvelopeExportTests`, `SelectedHitTriggerTests`,
`ModSourceRoutingAssignTests`, `ModulationAssignStateTests`,
`ModulationAutoOnTests`, `ModSourceStatusTests`, `ModulationHaloStyleTests`,
`KnobHaloTests`, `KnobDragTests`, `AssignTriggerCellsTests`, `HitPickerTests`,
`HitPickerCueTests`. See `docs/testing.md` for what each covers. The CPU cost
of envelopes is benchmarked by the "Waveguide envelopes" case
(`GroovyBoxBench`).

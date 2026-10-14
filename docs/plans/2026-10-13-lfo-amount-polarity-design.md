# LFO amount and polarity -- design

Date: 2026-10-13
Status: implemented (branch feat/lfo-amount-polarity)
Source: user feedback 2026-10-13. A bound LFO "always starts at the zero value of a knob" and "modulates the complete range of the parameter". There is no way to set where the modulation sits or how far it reaches.
Builds on:
- `docs/plans/2026-10-09-lfo-all-targets-design.md`: offsets, `ModTarget`, assign mode, the halo and range band.
- `docs/plans/2026-10-12-realtime-voices-b1-design.md` and `docs/plans/2026-10-13-realtime-voices-b2-b5-design.md`: synth-parameter targets on streamed engines.

## Problem

Today a binding adds `lfoOutput * depth` to the knob's normalised position:
- `lfoOutput` is bipolar (-1...+1).
- `depth` is 0...1 and defaults to 0.5.
- The result is clamped to the knob's ends.

A new binding therefore swings plus or minus half the knob's travel around the knob, which in practice covers the full range. With the knob in its lower half, the bottom of the swing sits clamped at zero for part of every cycle. Depth is only editable as a slider in the LFO window, away from the knob it affects.

## Goal

The knob position is where modulation starts. You set how far each binding reaches with an **amount**, dragged on the knob itself, and choose per LFO whether it swings both ways around the knob (**bipolar**) or to one side only (**unipolar**).

Success:
- A new binding moves the knob by a modest amount around (bipolar) or from (unipolar) its current position, not across the whole range.
- In unipolar mode the parameter never goes below the knob position for a positive amount, or above it for a negative one.
- The amount can be set by dragging on the knob in assign mode, and seen as the range band around the knob.
- Behaviour is identical for every target kind (FX, mix, synth), live and in export.

## Decisions (agreed with the user, 2026-10-13)

| Question | Decision |
|---|---|
| Model | Knob position plus a signed amount per binding (option 1 of the brainstorm), with a unipolar / bipolar switch. |
| Where the switch lives | Per LFO. Every binding of that LFO uses the same polarity. |
| One-sided "down only" | A negative amount in unipolar mode: the swing goes from the knob down. No third mode. |
| Old presets | No compatibility needed (none worth keeping). Decoding stays tolerant: missing keys get defaults, so old sessions still load. |
| Default for a new binding | Amount +0.15 of the knob's travel. |
| Default polarity for an LFO | Bipolar (today's behaviour). |

## 1. Model

- `LFOBinding.depth` (0...1) becomes `LFOBinding.amount: Double`, clamped to -1...+1. It is signed and in normalised knob space. Default for new bindings: 0.15.
- `LFO` gains `polarity: LFOPolarity` (`.bipolar` / `.unipolar`), default `.bipolar`. It is observable like the other user-facing LFO fields and read by the audio thread like `shape`.
- **Codable:** `amount` decodes from the `amount` key, falling back to the old `depth` key and then to 0.15; `polarity` defaults to `.bipolar` when missing. Encoding writes only `amount` and `polarity`.

## 2. Modulation math

One function, used by the live callback and by export (both go through `accumulateLFOs`):

```
contribution(output o in -1...1, amount a, polarity p) =
    p == .bipolar  ?  o * a                  // knob - |a| ... knob + |a|
                   :  (o + 1) / 2 * a        // knob ... knob + a (a may be negative)
```

- The contributions of all bindings on one target are summed into the offset table as today. Clamping to the knob's range stays where it is (`ModTarget.modulated`, `gdsp::modulated`).
- Unipolar with sample-and-hold and square shapes uses the same mapping: square alternates between the knob and knob + a.
- Nothing changes in C++: GroovyDSP already receives normalised offsets per slot, and only their values change.
- The `binding.depth != 0` skip becomes `binding.amount != 0`.

## 3. Halo and range band

`ModulationLookup.range` (a symmetric `sum |depth|`) is replaced by the reach below and above the knob:
- `reachDown` and `reachUp` are sums over the bindings on enabled LFOs:
  - bipolar adds `|a|` to both;
  - unipolar adds `a` to `reachUp` when `a > 0`, or `|a|` to `reachDown` when `a < 0`.
- `KnobView.haloArc` draws the faint band from `base - reachDown` to `base + reachUp`, clamped to 0...1. The live arc is unchanged: it shows `base + offset`.
- A unipolar binding therefore draws a band on one side of the knob only, which is the visual answer to "where does it modulate".

## 4. Assign mode: drag to set the amount

Today a click on a target in assign mode adds a binding with depth 0.5 and leaves assign mode. A click on an already bound target just leaves assign mode.

New behaviour of the capture layer in `AssignableTargetModifier`:
- **Click** (no drag): unchanged. It binds with the default amount 0.15, or for an already bound target it just leaves assign mode.
- **Drag** (vertical, past 2 pt):
  - On an unbound target, it binds on drag start.
  - On a bound target, it edits the existing binding.
  - The amount follows the drag: up is positive. It uses the same sensitivity as a knob drag (`200 * Preferences.knobDragSensitivity.multiplier` points for a change of 1.0), starts from the binding's current amount and is clamped to -1...+1.
  - The range band updates live while dragging, because the halo reads the binding.
  - Releasing leaves assign mode, as a click does.
- A small readout next to the "LFO n" tag shows the signed amount while dragging (for example "+0.32").

The drag-to-amount mapping is a pure function (start amount, vertical translation, sensitivity) to amount, so it is unit-testable without UI.

## 5. LFO window

- The per-binding slider becomes a signed amount slider, -1...+1. It has a centre mark, and double-click resets it to 0.15 (the existing double-click-reset preference applies). The value readout is signed ("+0.15" / "-0.40").
- The LFO header gets a two-state "BI / UNI" control next to the shape picker. It uses `Picker(.segmented)` per UI_GUIDELINES' control patterns.

## 6. Testing

- **Math:** the contribution function for both polarities, signs and shapes, including unipolar never below the knob for `a > 0` and never above it for `a < 0` over a full cycle.
- **Reach:** `reachDown` / `reachUp` for mixed bindings, disabled LFOs ignored.
- **Persistence:** `amount` and `polarity` round-trip; a session with the old `depth` key decodes to that amount and to bipolar.
- **Assign drag:** the pure mapping (up is positive, sensitivity, clamping, starting from an existing amount). A `ModulationAssignState` test checks that a drag on an unbound target binds and sets the amount, and that a drag on a bound target edits it without adding a second binding.
- **Callback:** through `sequencerRender`, a unipolar binding with a positive amount on an FX target keeps the applied parameter at or above the knob value, and with a negative amount at or below it.
- **Streamed synth target:** the same check through `gdsp_render` (offset row never negative for unipolar +).
- **Export:** a unipolar binding exports differently from a bipolar one with the same amount.

## 7. Docs

- UI_GUIDELINES: the drag-to-amount gesture and the one-sided band.
- TODO: tick the user feedback item.
- README: the LFO bullet mentions amount and polarity.
- The testing map.

## Out of scope

- A polarity per binding (decided per LFO).
- Editing the amount outside assign mode, for example with a modifier-drag on a bound knob. Revisit if assign mode proves clumsy.
- Envelope followers and other modulation sources.
- Showing per-binding amounts separately when several LFOs drive one knob (the band shows their combined reach).

## Risks

- **The drag gesture versus the capture layer.** The capture layer is a `Button` today, because `onTapGesture` let focus slip to the knob below. A drag gesture must keep absorbing input the same way. The plan keeps the `Button` for clicks and adds a high-priority `DragGesture` on the same layer, checked by hand in the manual list.
- **A sum of amounts above 1.** Several bindings on one knob can reach past its ends. Clamping already handles this; the band is clamped the same way.

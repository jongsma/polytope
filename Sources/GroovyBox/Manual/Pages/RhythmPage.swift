extension ManualPage {
    static let rhythm = ManualPage(id: "rhythm", part: .using, title: "Rhythm generators", markdown: #"""
    # Rhythm generators

    Every track has a rhythm mode. In **Manual** you set the steps yourself. The other eight modes are generators: they write the track's pattern from a few settings, so you can turn a knob and hear a new rhythm instead of clicking steps one by one.

    ## Choosing a mode

    The **RHYTHM** menu, under the editor's tabs, shows the selected track's mode and lists them all: Manual, Euclidean, Aksak, Phase, Poly, Drunk, Golomb, Fib and Cell. Pick one and the track's steps are rewritten at once. Once chosen, the menu and the grid show the generator's full name, such as Euclidean (Bjorklund) or Drunk Drummer. In the grid, a generated track shows its generator's name under the track name.

    The **RHYTHM** tab shows the controls of the current mode. Changes to the pattern are in the undo history, so Cmd+Z takes them back; PAN SPREAD and TIMBRE DRIFT are not.

    - **Switching to a generator** keeps the Manual pattern you had. Choose Manual again from the menu and that pattern comes back.
    - **Editing a generated track by hand**, in the grid or with the Manual tools, turns it into a Manual track that keeps the pattern it showed. Phase is the exception; see [Phase](manual:rhythm-phase).

    ## Generators and track length

    A generator always writes over the track's own length, set with LENGTH on the TRACK tab (see [Track settings](manual:track)). Change the length and the generator rewrites the pattern to fit.

    Two generators carry a length of their own, and it is the same number as the track's LENGTH:

    - **Euclidean**: its STEPS knob is the track length. Turning STEPS changes LENGTH, and changing LENGTH moves STEPS.
    - **Polyrhythm**: the larger of its two step counts is the track length.

    Most generators also have a **ROTATE** knob. It moves the whole pattern later by that many steps, from 0 to one less than the track length; hits pushed past the end come round to the start. Velocities you set move with their hits.

    ## Mutate, Randomise and Back

    Next to the RHYTHM menu is a row of small buttons for the selected track: Undo and Redo, then three for the pattern, then Copy, Paste and Clear (see [The step grid](manual:grid)). The three pattern buttons are:

    - **Mutate** (the wand): a small change. On a Manual track it flips one to three steps; on a generator it nudges one setting, such as one more or one fewer beat.
    - **Randomise** (the dice): a new random pattern in the same mode. Generators get new settings and a new rotation. The mode and the track length stay.
    - **Back** (the clock arrow): returns to the pattern from before the last Mutate or Randomise. It remembers up to 16 rolls per track.

    Mutate and Randomise are also in the undo history.

    ## The mini step lane

    Under the menus, the mini step lane shows the track's pattern for the same page as the grid. It appears for three modes:

    - **Manual**: one row you can click to turn steps on and off. Hide it with **Hide mini step lane** in [Preferences](manual:preferences).
    - **Phase**: the source, the shifted copy and the result.
    - **Polyrhythm**: stem A, stem B and the result.

    The other generators do not show the mini step lane; their controls and the grid already show the result.

    A hit that an envelope fires on through **Selected hits** shows a small dot in the corner of its cell in the mini step lane (on the Manual row and on the **RESULT** row); point at it to see which envelopes. See [LFO routing](manual:lfo-routing).

    ## Manual {#rhythm-manual}

    You set every step yourself, in the grid or in the mini step lane. The RHYTHM tab holds tools that rewrite the row in one go. They work on the track's steps up to its length; steps past the end stay as they were. Each tool is one undo step. Used on a generated track, they first turn it into a Manual track with the pattern it showed.

    [How it works](manual:depth-rhythm-manual)

    ### FILL

    Replaces the row with a basic pattern. Steps that are switched on start at velocity 100.

    | Button | Steps that play |
    | --- | --- |
    | 4/4 | Every 4th step from step 1: four on the floor |
    | 8ths | Every 2nd step from step 1 |
    | 16ths | Every step |
    | Offbeat | Every 4th step from step 3: the off-beat hi-hat |
    | Backbeat | Every 8th step from step 5: the snare on 2 and 4 |
    | Clear | No steps |

    FILL Clear only turns the steps off and keeps their velocities; Clear Pattern also sets every velocity back to 100.

    ### SHIFT

    The two arrow buttons move the whole row one step earlier or later. The step that falls off one end comes back at the other. Velocities and notes move with their hits.

    ### TRANSFORM

    - **Invert** flips every step: hits become rests and rests become hits. Newly switched-on steps play at velocity 100.
    - **Reverse** plays the row backwards. Velocities and notes move with their hits.
    - **Invert To** writes the inverse of this row onto another track, which you pick from the menu. That track becomes a Manual track and keeps its own length; this row stays as it is. If the other track is longer, the inverse repeats to fill it.

    Invert To is the quick way to make two parts that never play together. For example, write a closed hi-hat pattern on HIHAT, then choose **Invert To** and **OPEN**: the open hat now plays on every step where the closed hat rests, and the two hats never collide.

    ## Euclidean {#rhythm-euclidean}

    Spreads a number of beats as evenly as possible over the track's steps. Many traditional rhythms come out this way: 3 beats over 8 steps is the tresillo, 5 over 16 a bossa nova feel. Use it for grooves that sound natural at almost any setting.

    - **BEATS (K)**: how many hits, from 0 up to the track length.
    - **STEPS (N)**: the number of steps the beats are spread over, from 1 to 64. This is the track length; see Generators and track length, near the top of this page.
    - **ROTATE**: moves the pattern later, so the first beat lands somewhere else.
    - **Preset buttons**: Clave E(3,8), Son E(5,8), Aksak E(4,9), Bossa E(5,16) and Samba E(7,16). Each sets both BEATS and STEPS, so it also sets the track length.

    [How it works](manual:depth-rhythm-euclidean)

    ## Aksak {#rhythm-aksak}

    Builds an uneven meter from groups of 2 and 3 steps, as in Balkan and Turkish music. Each group starts with a hit, so 3 + 2 + 2 gives a long-short-short limp. Use it for odd meters and lopsided grooves.

    - **The group buttons** show the groups in order, with the total above them, for example 3 + 2 + 2 = 7. Click a group to remove it.
    - **+2** and **+3** add a group at the end.
    - **Preset buttons**: 5 = [2,3], 7a = [3,2,2], 7b = [2,2,3], 8 = [3,3,2] and 10 = [2,3,2,3].
    - **ROTATE**: moves the pattern later.

    The groups play once per loop of the track. If they add up to less than the track length, the remaining steps are silent; set LENGTH on the TRACK tab to the total to loop the meter seamlessly.

    [How it works](manual:depth-rhythm-aksak)

    ## Phase {#rhythm-phase}

    Plays a pattern against a shifted copy of itself, after Steve Reich's phase pieces. The two layers, called stems, interlock into a new combined rhythm. Use it to turn a simple figure into a busier, stereo one.

    Choosing Phase takes the track's current pattern as the source. You can keep editing the source in the grid or in the **SOURCE** row of the mini step lane; the track stays a Phase track. The mini step lane also shows the shifted copy (labelled with its shift, such as +3 SHIFT) and the **RESULT**.

    - **OFFSET**: how many steps later the copy plays, from 0 to one less than the track length. At 0 the two stems play together.
    - **PAN SPREAD**: places the source to the left and the copy to the right, from 0 (both centred) to 1 (fully apart). A new pattern starts at 0.6; you can change that starting value in [Preferences](manual:preferences).
    - **TIMBRE DRIFT**: plays the copy with a slightly different sound: its knob settings are moved a little away from the track's. At 0 both stems sound the same. A new pattern starts at 0.15, also set in Preferences.
    - **ROTATE**: moves the whole result later.

    The two stems take their stereo position from PAN SPREAD rather than from the track's pan.

    [How it works](manual:depth-rhythm-phase)

    ## Polyrhythm {#rhythm-polyrhythm}

    Runs two Euclidean patterns on one track, each with its own beats and steps. Stem A plays to the left and stem B to the right. Use it for two interlocking figures from one sound, such as 3 beats against 4.

    - **STEM A: K1 and N1**: the beats and steps of the first pattern.
    - **STEM B: K2 and N2**: the beats and steps of the second pattern.
    - **PAN SPREAD**: how far apart the stems sit, from 0 (centred) to 1.
    - **TIMBRE DRIFT**: plays stem B with a slightly different sound, as in [Phase](manual:rhythm-phase).
    - **ROTATE**: moves the whole result later.

    The larger of N1 and N2 is the track length. The shorter stem plays its pattern once and then rests until the track loops. The mini step lane shows **STEM A**, **STEM B** and the **RESULT**.

    [How it works](manual:depth-rhythm-polyrhythm)

    ## Drunk {#rhythm-drunk}

    Random hits: each step plays or rests by chance. Use it for loose fills, ghost notes or a quick starting point to edit by hand.

    - **DENSITY**: the chance that a step plays, from 0 (none) to 1 (every step).
    - **REROLL**: a new random pattern at the same density.
    - **ROTATE**: moves the pattern later.

    The pattern stays the same while it plays. A new one is drawn each time the track is rewritten: when you turn DENSITY or ROTATE, press REROLL, or change the track length.

    [How it works](manual:depth-rhythm-drunk)

    ## Golomb {#rhythm-golomb}

    Places hits on the marks of a Golomb ruler: a ruler where no two marks are the same distance apart as any other two. At every order from 4 to 8 the gaps between the hits are all different, so the pattern never settles into a regular pulse. Use it for sparse, off-kilter accents.

    - **ORDER**: the number of marks, from 4 to 8. The text beside the knob names the ruler, such as Order 5 Golomb ruler.
    - **ROTATE**: moves the pattern later.

    Marks past the track length are dropped. To hear every mark, the track needs at least 8 steps for order 4, 13 for order 5, 18 for order 6, 26 for order 7 and 35 for order 8.

    [How it works](manual:depth-rhythm-golomb)

    ## Fibonacci {#rhythm-fibonacci}

    Places hits on the Fibonacci numbers: 0, 1, 2, 3, 5, 8, 13, 21 and so on, where each number is the sum of the two before it. Counting the first step as 0, the hits bunch up at the start and spread out after. Use it for patterns that open up over the bar.

    - **BEGIN** and **END**: the range of Fibonacci numbers to use. Type a number and it snaps to the nearest Fibonacci number; the arrows jump to the next or previous one. BEGIN never goes above END. END goes up to 4807526976.
    - **WRAP**: what happens to numbers at or past the track length. Off drops them. On folds them back onto the track, so on 16 steps the number 21 lands on step 5 (counting from 0). With WRAP on, high ranges give new patterns.
    - **ROTATE**: moves the pattern later.

    The readout on the right lists the steps that play, counting from 0, and below it the numbers that wrap (shown as number:step) or are dropped.

    [How it works](manual:depth-rhythm-fibonacci)

    ## Cellular {#rhythm-cellular}

    Grows a pattern with a cellular automaton: a row of cells, each on or off, that changes generation by generation by a simple rule. The pattern starts with the middle cell on (the two middle cells for an even length), runs for half the track length in generations, and plays the last row. Use it for patterns that sound structured but are hard to predict.

    - **RULE**: the rule number, from 0 to 255; the knob's label shows the current rule. Neighbouring numbers can sound completely different, so try the presets first.
    - **ROTATE**: moves the pattern later.
    - **Preset buttons**: Rule 30 (chaotic), Rule 90 (fractal), Rule 110 (complex), Rule 150 (symmetric) and Rule 182 (dense).

    [How it works](manual:depth-rhythm-cellular)
    """#)
}

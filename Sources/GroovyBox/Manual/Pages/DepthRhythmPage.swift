extension ManualPage {
    static let depthRhythm = ManualPage(id: "depth-rhythm", part: .inDepth, title: "Rhythm algorithms", markdown: #"""
    # Rhythm algorithms

    How each rhythm generator decides which steps play, and why the patterns sound the way they do. Each section explains the idea behind the controls on the Rhythm page.

    A generator is a small rule that turns a few numbers into a row of hits and rests. It always writes over the track's own length, and it writes the whole row at once: the pattern does not change while it plays, only when you change a setting or the track length. The examples below show one row each, with `x` for a hit and `.` for a rest, at the settings the text names, before any rotation. Where a section counts steps, the first step is step 0.

    ## Manual {#depth-rhythm-manual}

    You set every step yourself, in the grid or in the mini step lane. Manual is the one mode without a rule: the row is exactly what you entered, and nothing rewrites it unless you ask.

    ### How it works

    A Manual row is a list of steps, each on or off, with its own velocity and note. The FILL buttons each write a simple rule: a step plays when it is at or after a start step and a whole number of intervals past it. **4/4** starts at 0 with an interval of 4, **8ths** at 0 with 2, **16ths** at 0 with 1, **Offbeat** at 2 with 4 and **Backbeat** at 4 with 8. On 16 steps, Offbeat gives:

    ```
    . . x . . . x . . . x . . . x .
    ```

    **Invert** swaps hits and rests. **Invert To** writes the inverse onto another track; if that track is longer, the inverse repeats from the start, step for step, to fill it.

    ### What the controls do

    - **FILL** replaces the whole row with one of those rules.
    - **SHIFT** moves the row one step with wrap-around. Manual has no ROTATE; SHIFT changes the steps themselves.
    - Editing a generated track by hand turns it into Manual with the row it showed, rotation included, so nothing jumps. Phase is the exception: there you edit its source.

    Controls at a glance: [Manual](manual:rhythm-manual)

    ## Euclidean {#depth-rhythm-euclidean}

    Spreads a number of beats as evenly as possible over the track's steps. When the beats do not divide the steps exactly, the gaps between hits come in just two sizes, one step apart, and the longer and shorter gaps are themselves spread as evenly as possible. That balance between even and uneven is what makes so many of these patterns sound like rhythms people already play.

    ### How it works

    Polytope uses Bjorklund's method, which works like Euclid's algorithm for the greatest common divisor. Start with one group per beat and one per rest. Then, round after round, attach one group from the end of the line to each group at the front, until at most one leftover group remains. Then read the groups in order. For 3 beats over 8 steps, the tresillo:

    ```
    start:   [x] [x] [x] [.] [.] [.] [.] [.]
    round 1: [x .] [x .] [x .] [.] [.]
    round 2: [x . .] [x . .] [x .]
    result:  x . . x . . x .
    ```

    The gaps are 3, 3 and 2 steps. With BEATS at 0 the row is silent; with BEATS equal to STEPS every step plays.

    ### What the controls do

    - **BEATS (K)** sets the number of hits, **STEPS (N)** the length they are spread over, which is the track length.
    - **ROTATE** starts the same cycle of gaps elsewhere. E(5,8) rotated by different amounts gives several distinct Latin and African rhythms; the cinquillo is one of them.

    ### Background

    Godfried Toussaint, "The Euclidean Algorithm Generates Traditional Musical Rhythms", *Proceedings of BRIDGES*, 2005, showed that these patterns reproduce rhythms from around the world. The method comes from E. Bjorklund, "The Theory of Rep-Rate Pattern Generation in the SNS Timing System" (2003), written to spread timing pulses evenly in a particle accelerator.

    Controls at a glance: [Euclidean](manual:rhythm-euclidean)

    ## Aksak {#depth-rhythm-aksak}

    Builds an uneven meter from groups of 2 and 3 steps, as in Balkan and Turkish music. *Aksak* is Turkish for "limping": the beat is regular at the level of the steps, but the larger pulses arrive at two different spacings, short and long, so the music seems to stumble forward.

    ### How it works

    The groups are laid end to end from step 0, and the first step of each group plays. For 3 + 2 + 2 over 7 steps:

    ```
    x . . x . x .
    ```

    That is a 7/8 bar felt as long-short-short. The hits fall at the running totals of the groups, so the order matters: 2 + 2 + 3 has the same hits per bar but limps the other way round.

    ### What the controls do

    - **The group buttons**, **+2** and **+3** build the list. Groups that would start past the track length are dropped, and if the groups add up to less than the length, the remaining steps are silent until the track loops.
    - **ROTATE** moves where the limp starts against the other tracks.

    ### Background

    The Romanian ethnomusicologist Constantin Brăiloiu named and described the aksak family in "Le rythme aksak" (1951). Dave Brubeck's "Blue Rondo a la Turk" (1959) brought a 2 + 2 + 2 + 3 grouping to jazz audiences.

    Controls at a glance: [Aksak](manual:rhythm-aksak)

    ## Polyrhythm {#depth-rhythm-polyrhythm}

    Runs two Euclidean patterns on one track, each with its own beats and steps. Each pattern is a stem: stem A plays to the left and stem B to the right, so you hear two players on one sound.

    ### How it works

    Each stem is built exactly as in [Euclidean](manual:depth-rhythm-euclidean). For 3 beats against 4, both over 12 steps:

    ```
    stem A:  x . . . x . . . x . . .
    stem B:  x . . x . . x . . x . .
    result:  x . . x x . x . x x . .
    ```

    The result is every step where either stem plays. Where both play, on step 0 here, both voices sound, one on each side. Twelve steps hold 3 and 4 evenly because 12 is a multiple of both; the stems meet only on step 0.

    ### What the controls do

    - **K1 and N1**, **K2 and N2** set the two stems. The larger N is the track length. A stem with a smaller N plays its pattern once and then rests until the track loops; it does not repeat to fill the length. For a true cross-rhythm, give both stems the same N and different K.
    - **PAN SPREAD** and **TIMBRE DRIFT**: see Two stems and timbre drift, below.
    - **ROTATE** moves both stems together.

    Controls at a glance: [Polyrhythm](manual:rhythm-polyrhythm)

    ## Phase {#depth-rhythm-phase}

    Plays a pattern against a shifted copy of itself, after Steve Reich's phase pieces. Reich found that a short figure played against itself, slightly out of step, makes new rhythms that neither part plays alone.

    ### How it works

    The source is the track's pattern. The copy is the same row moved later by OFFSET steps, with the steps that fall off the end coming back at the start. Here the source is the tresillo (Euclidean, 3 beats over 8 steps) with OFFSET at 2:

    ```
    source:  x . . x . . x .
    copy:    x . x . . x . .
    result:  x . x x . x x .
    ```

    Where both stems play, as on step 0, both voices sound. Because the copy wraps around, every OFFSET from 0 to the length minus one is a different phase, and stepping through them one by one walks from unison, through every alignment, back to unison.

    ### What the controls do

    - **OFFSET** is the shift. At 0 the two stems play together.
    - **PAN SPREAD** and **TIMBRE DRIFT**: see Two stems and timbre drift, below.
    - **ROTATE** moves the whole result, source and copy together.

    ### Background

    Steve Reich, *Piano Phase* (1967): two pianists play the same twelve-note figure; one slowly speeds up until it is a note ahead, then holds. *Clapping Music* (1972) does the same in single steps, as Phase does: one player shifts by one beat at a time until the two are back in unison.

    Controls at a glance: [Phase](manual:rhythm-phase)

    ## Golomb {#depth-rhythm-golomb}

    Places hits on the marks of a Golomb ruler: a ruler where no two pairs of marks are the same distance apart. Since every pair of hits is a different distance apart, no interval repeats, and the ear finds no steady pulse to lock onto.

    ### How it works

    Each ORDER picks a fixed set of marks, counted in steps from step 0:

    | Order | Marks | Every distance different |
    | --- | --- | --- |
    | 4 | 0, 1, 3, 7 | yes |
    | 5 | 0, 1, 3, 7, 12 | yes |
    | 6 | 0, 1, 4, 10, 12, 17 | yes, and the shortest such ruler |
    | 7 | 0, 1, 4, 10, 18, 23, 25 | yes, and the shortest such ruler |
    | 8 | 0, 1, 4, 9, 15, 22, 32, 34 | yes, and the shortest such ruler |

    Every order is a true Golomb ruler. Orders 6, 7 and 8 are the shortest rulers of their size. Marks past the end of the track are left out, so on 16 steps order 7 plays four hits and order 8 five. Order 5 on 16 steps:

    ```
    x x . x . . . x . . . . x . . .
    ```

    ### What the controls do

    - **ORDER** (4 to 8) is the number of marks. Marks at or past the track length are dropped, so on 16 steps order 6 plays five marks, order 7 four and order 8 five.
    - **ROTATE** moves the cluster of close hits around the bar.

    ### Background

    The rulers are named after the mathematician Solomon W. Golomb. Outside music they place radio antennas and sensors so that no spacing is measured twice.

    Controls at a glance: [Golomb](manual:rhythm-golomb)

    ## Drunk Drummer {#depth-rhythm-drunk}

    Random hits: each step plays or rests by chance. Every step decides on its own, like a separate coin toss, with DENSITY as the chance of a hit; one step's result says nothing about the next.

    ### How it works

    For each step, a random number between 0 and 1 is drawn, and the step plays when the number is below DENSITY. On average a row gets DENSITY times the length hits, but any single row can have more or fewer. At DENSITY 0.5 over 16 steps, one possible result, with the expected 8 hits:

    ```
    x . x x . . . x x . x . . x . x
    ```

    At that density most rows have between 6 and 10 hits, and runs of three or four hits or rests in a row are normal: chance is lumpier than people expect. DENSITY 0 is always silent and 1 always plays every step.

    ### What the controls do

    - **DENSITY** (0 to 1) is the chance per step. Turning it draws a new row.
    - **REROLL** draws a new row at the same density.
    - **ROTATE** moves the row; it also draws a new one, since every rewrite does.

    The row stays fixed while it plays, so a pattern you like keeps playing until you change it.

    Controls at a glance: [Drunk Drummer](manual:rhythm-drunk)

    ## Fibonacci {#depth-rhythm-fibonacci}

    Places hits on the Fibonacci numbers, where each number is the sum of the two before it: 0, 1, 2, 3, 5, 8, 13, 21, 34, 55 and on. The gaps between them grow by a factor that approaches 1.618, the golden ratio, so the hits crowd together at the start of the bar and thin out after it.

    ### How it works

    Each Fibonacci number from BEGIN to END becomes a step. With the default range, 0 to 55, on 16 steps, the steps 0, 1, 2, 3, 5, 8 and 13 play; 21, 34 and 55 are past the end and dropped:

    ```
    WRAP off:  x x x x . x . . x . . . . x . .
    WRAP on:   x x x x . x . x x . . . . x . .
    ```

    With WRAP on, a number past the end is divided by the length and its remainder used: 21 lands on step 5, 34 on step 2 and 55 on step 7. Two of those fall on steps already playing, so only step 7 is new.

    ### What the controls do

    - **BEGIN** and **END** pick a window of the sequence. A high window with WRAP off is silent on a short track; with WRAP on, the remainders of large Fibonacci numbers jump about, so high windows give new, less predictable patterns.
    - **WRAP** folds numbers past the end back onto the track.
    - **ROTATE** moves the dense cluster away from step 0.

    ### Background

    Leonardo of Pisa, known as Fibonacci, set out the sequence in *Liber Abaci* (1202), though it was known in Indian prosody centuries earlier, where it counts the rhythms that can be built from short and long syllables.

    Controls at a glance: [Fibonacci](manual:rhythm-fibonacci)

    ## Cellular automaton {#depth-rhythm-cellular}

    Grows a pattern with a cellular automaton: a row of cells, each on or off, that changes generation by generation by a simple rule. Each cell's next state depends only on itself and its two neighbours, yet some rules grow patterns that look random, others clean fractals.

    ### How it works

    The row is the track: one cell per step. The middle cell starts on (the two middle cells on an even length). Each generation, every cell looks at its left neighbour, itself and its right neighbour. Those three on-or-off cells make 8 possible combinations, and the 8 binary digits of RULE say which combinations turn the cell on. Cells past the ends count as off. After half the track length in generations, the last row plays.

    Rule 30 on 16 steps, generation by generation:

    ```
    gen 0:  . . . . . . . x x . . . . . . .
    gen 1:  . . . . . . x x . x . . . . . .
    gen 2:  . . . . . x x . . x x . . . . .
    gen 3:  . . . . x x . x x x . x . . . .
    gen 4:  . . . x x . . x . . . x x . . .
    gen 5:  . . x x . x x x x . x x . x . .
    gen 6:  . x x . . x . . . . x . . x x .
    gen 7:  x x . x x x x . . x x x x x . x
    gen 8:  x . . x . . . x x x . . . . . x
    ```

    The last row, generation 8, is what plays.

    ### What the controls do

    - **RULE** (0 to 255) picks one of the 256 rules. Rules with close numbers can behave completely differently.
    - **ROTATE** moves the result. Some rules are symmetric, and rotation is the way to break that symmetry.
    - **The presets**: Rule 30 is chaotic, Rule 90 draws a fractal, Sierpinski's triangle, Rule 110 builds complex structures, Rule 150 stays symmetric, Rule 182 fills in densely. Rule 90 on 8, 16 or 32 steps leaves only the two end cells on; try 12 or 24 steps.

    ### Background

    Stephen Wolfram, "Statistical Mechanics of Cellular Automata", *Reviews of Modern Physics*, 1983, set out the 256 elementary rules and their numbering.

    Controls at a glance: [Cellular automaton](manual:rhythm-cellular)

    ## Rotation

    The ROTATE control shifts a generated pattern around the track without changing it. It is applied after the generator has written the row: every hit moves later by ROTATE steps, and hits pushed past the end come round to the start. The gaps between hits stay the same, so the rhythm keeps its character but starts at a different point in it. The tresillo, Euclidean 3 over 8, rotated by 2:

    ```
    x . x . . x . .
    ```

    Rotation matters most against the other tracks: the same pattern rotated against a steady kick moves its accents onto and off the beat. The velocities you set move with their hits. ROTATE runs from 0 to one less than the track length; on a two-stem track it moves both stems together. Manual tracks have no ROTATE; use SHIFT, which moves the steps themselves.

    ## Two stems and timbre drift

    Phase and Polyrhythm make two stems, panned left and right. Each stem triggers its own voice, so on a step where both play, two hits sound at once, one on each side. The result row in the grid is the steps where either stem plays.

    **PAN SPREAD** (0 to 1) sets how far apart the stems sit: stem A, or the source, at minus PAN SPREAD, and stem B, or the copy, at plus PAN SPREAD, on a pan scale where -1 is fully left and +1 fully right. The stems take their position from PAN SPREAD, not from the track's pan.

    **TIMBRE DRIFT** (0 to 1) plays stem B with a slightly different sound, as two players on the same instrument never sound alike. Every continuous knob of the track's engine is moved for stem B by:

    ```
    offset = u * DRIFT * 0.25 * (knob range)
    ```

    Here `u` is a fixed random number between -1 and +1, drawn once for each knob of each track. Menus and TUNE are never moved, so stem B plays the same notes, and an offset never takes a knob outside its range. Because `u` stays fixed, turning TIMBRE DRIFT up pushes the same difference further rather than rolling a new one, and the drifted sound is the same every time you open the session or export it. At 0 the stems sound identical; at 1 a knob can move by up to a quarter of its range.
    """#)
}

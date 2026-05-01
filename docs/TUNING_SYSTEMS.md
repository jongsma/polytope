# Tuning Systems -- Swift Implementation Spec

Reference document for implementing alternative pitch systems in Swift.
Companion to `NEW_SYNTH_ENGINES.md`, `DELAY_EFFECTS.md`, `REVERB_EFFECTS.md`, and
`MASTER_BUS_EFFECTS.md`. All tuning systems conform to a single protocol, so engines
and sequencer lanes can be retuned without changes to their internal DSP.

```swift
protocol TuningSystem {
    /// Returns frequency in Hz for a given degree index in the tuning.
    /// `degree` may be any integer; the tuning system handles octave (or
    /// pseudo-octave) wrapping internally.
    func frequency(forDegree degree: Int) -> Double

    /// Number of degrees per repetition unit (octave, tritave, or non-repeating).
    /// Returns nil for non-octave-repeating systems (Carlos Alpha/Beta/Gamma).
    var degreesPerOctave: Int? { get }

    /// Reference pitch in Hz (typically the "1/1" or tonic).
    var referenceFreq: Double { get set }

    /// Human-readable name (e.g. "Hexany 1-3-5-7", "19-TET", "Partch 43").
    var name: String { get }

    /// Optional: degree labels for UI display (e.g. "5/4", "+316¢", "F♯").
    func label(forDegree degree: Int) -> String
}
```

The reference frequency `referenceFreq` is the frequency of degree 0. By convention
set this to the project's global root (e.g. 261.63 Hz for C4, or 220.0 Hz for A3).
All other degrees are computed relative to this anchor.

Integration points with existing engines:
- **Modal engine**: `base_freq` → `tuning.frequency(forDegree: padIndex)`
- **FM, Subtractive, PD, Pulsar, Scanned, VOSIM**: `osc_freq` / `car_freq` /
  `glottal_freq` → same substitution
- **Step sequencer**: each lane has a `pitchDegree: Int` per step; the tuning
  system maps this to Hz at render time
- **Modal reverb (`preset = 3`, tuned modes)**: mode frequencies derived from the
  same tuning instance, locking source and space to the same pitch lattice

---

## Systems

### 1. Equal Division of the Octave (N-TET) -- Blackwood / Darreg

**Technique:** The simplest non-12 family: divide the octave into N equal logarithmic
steps. Each system has a recognisable character determined by which just-intonation
intervals it approximates well and which it distorts. 12-TET is the cultural default;
all others sound progressively more alien as N moves away from 12.

**Frequency formula:**
```
freq(degree) = referenceFreq * 2^(degree / N)
```

**Selected systems and their character:**

| N  | Step (cents) | Approximated intervals well                | Character |
|----|--------------|--------------------------------------------|-----------|
| 5  | 240.00       | None precisely; rough fifths               | Slendro-like, gamelan |
| 7  | 171.43       | Pelog approximation                        | Indonesian, "neutral" |
| 12 | 100.00       | 3/2, 4/3 (cents error: 2)                  | Western default |
| 13 | 92.31        | None — "anti-diatonic"                     | Disorienting, alien |
| 15 | 80.00        | 5/4, 6/5 well; bad 3/2                     | Smooth thirds, weak fifths |
| 17 | 70.59        | 3/2 excellent, neutral 3rds                | Aggressive, "Turkish" |
| 19 | 63.16        | 5/4, 6/5 (meantone)                        | Smooth, Renaissance-flavoured |
| 22 | 54.55        | 3/2, 5/4, 7/4 all well (5-limit + 7-limit) | Clean, "porcupine" temperament |
| 24 | 50.00        | 12-TET subset + quarter-tones              | Middle Eastern, blue notes |
| 31 | 38.71        | 5/4, 6/5, 7/4, 11/8 all excellent          | Best 11-limit equal temperament |
| 41 | 29.27        | 3/2, 5/4, 7/4, 11/8, 13/8 all excellent    | Near-just, microtonal |
| 53 | 22.64        | 3/2 essentially perfect                    | Pythagorean / comma-accurate |

**Parameters (3):**
| Parameter      | Range     | Default | Description                              |
|----------------|-----------|---------|------------------------------------------|
| divisions      | 5–72      | 12      | N (steps per octave, integer)            |
| referenceFreq  | 20–4000   | 261.63  | Frequency of degree 0 (Hz)               |
| referenceDegree| -36–36    | 0       | Which degree is the reference (integer)  |

**Swift notes:**
- Trivially cheap: one `pow(2.0, Double(degree) / Double(divisions))` per pitch lookup.
  Cache the table at init for the typical degree range (-36 to +36) — 73 entries × 8
  bytes = 584 bytes per tuning instance.
- `referenceDegree` lets you pin "A = 440 Hz" at any degree of the scale. Useful when
  switching between 19-TET and 22-TET while keeping concert pitch.
- Display labels: cents from reference is usually clearest. Format as
  `String(format: "%+.0f¢", Double(degree) * 1200.0 / Double(divisions))`.
- For drum-machine use, 17-TET, 19-TET, and 22-TET are the most musically forgiving
  alternatives to 12. Below 12 (5, 7) you get genuinely different tonal worlds; above
  31 the differences become subtle except on long sustained tones.

**Recommended starting presets for the UI:**
Slendro (5), Pelog approx (7), 12-TET (12), Quarter-tones (24), 19-TET (19),
22-TET (22), 31-TET (31), Comma-accurate (53).

---

### 2. Just Intonation Lattices -- Tenney / Wilson Tuples

**Technique:** Pitches are defined as integer ratios of small primes (2, 3, 5, 7, 11,
13). The "limit" of a JI system is the largest prime used: 5-limit uses ratios built
only from 2, 3, 5; 7-limit adds the harmonic 7th; 11-limit adds neutral seconds and
narrow tritones impossible in any equal temperament.

Unlike N-TET, there is no fixed step size — each pitch is a separate exact ratio
relative to the reference. The result is acoustic *consonance* (overtones of different
notes coincide, producing beating-free harmonies) at the cost of being unable to
modulate freely between keys.

**Common scales:**

**Pythagorean (3-limit, 12 notes):**
```
[1/1, 256/243, 9/8, 32/27, 81/64, 4/3, 729/512, 3/2, 128/81, 27/16, 16/9, 243/128]
```
Pure fifths and fourths; thirds are rough (81/64 ≈ 408 cents vs just 386).

**5-limit symmetric (Ptolemy intense diatonic, 7 notes):**
```
[1/1, 9/8, 5/4, 4/3, 3/2, 5/3, 15/8]
```
Pure thirds and fifths; major scale at its acoustic best.

**7-limit tonality diamond (Partch's 11-limit set, simplified to 7-limit, 13 notes):**
```
[1/1, 8/7, 7/6, 6/5, 5/4, 4/3, 7/5, 10/7, 3/2, 8/5, 5/3, 12/7, 7/4]
```
Adds the harmonic 7th (7/4 = 969 cents — between minor and major 7th). Distinctive
"blue note" character; foundation for blues, barbershop close harmony, and Partch.

**Partch 43-tone (full 11-limit):**
The complete tonality diamond at the 11-limit:
```
1/1, 81/80, 33/32, 21/20, 16/15, 12/11, 11/10, 10/9, 9/8, 8/7, 7/6, 32/27,
6/5, 11/9, 5/4, 14/11, 9/7, 21/16, 4/3, 27/20, 11/8, 7/5, 10/7, 16/11, 40/27,
3/2, 32/21, 14/9, 11/7, 8/5, 18/11, 5/3, 27/16, 12/7, 7/4, 16/9, 9/5, 20/11,
11/6, 15/8, 40/21, 64/33, 160/81
```
43 pitches per octave. Implement as a static `[Double]` ratio table; degrees beyond
the table wrap with octave multiplication.

**Frequency formula (general):**
```
freq(degree) = referenceFreq * ratio[degree mod n] * pow(2.0, floor(Double(degree) / Double(n)))
```

**Parameters (3):**
| Parameter      | Range     | Default | Description                              |
|----------------|-----------|---------|------------------------------------------|
| scalePreset    | 0–4       | 2       | 0=Pythagorean, 1=5-limit diatonic, 2=7-limit diamond, 3=Partch 43, 4=Custom |
| referenceFreq  | 20–4000   | 261.63  | Frequency of 1/1 (Hz)                    |
| customRatios   | (array)   | []      | User-supplied ratio table (preset=4)     |

**Swift notes:**
- Store ratios as `(numerator: Int, denominator: Int)` tuples, not `Double`. This
  preserves exact arithmetic for compositional logic (e.g. detecting that 9/8 × 4/3
  = 3/2 exactly). Convert to Double only at the final frequency computation.
- For UI labels: render the ratio directly (`"5/4"`, `"11/8"`) rather than cents.
  Ratios are the native vocabulary of JI; cents are a translation.
- The Partch 43 table is best read from a static file at init rather than typed inline.
  Include it as a `.json` resource bundled with the app.
- Combine with the Modal engine's `preset 4` (custom mode ratios) for true Partch
  Cloud-Chamber-Bowls character: tune both the strike pitch and the modal ratios
  from the same JI lattice.

**Why this matters for percussion:** struck/resonant timbres (your Modal engine,
Modal reverb, Bell preset) sustain long enough that beating between near-just and
truly-just intervals is *audible*. JI tunings come alive on these instruments in a
way that doesn't happen on fast plucked or transient sounds.

---

### 3. Wilson Combination Product Sets (CPS) -- Hexany, Dekany, Eikosany

**Technique:** Erv Wilson's CPS construction takes a set of N "factors" (small
integers, usually primes or products of primes) and generates pitches by taking all
possible combinations of K factors at a time. The number of resulting pitches is
"N choose K". The geometry is high-dimensional but projects cleanly onto musically
useful structures:

- **Hexany** = 4 factors choose 2 = 6 pitches. Octahedron in 4D.
- **Dekany** = 5 factors choose 2 = 10 pitches. Or 5 choose 3, also 10.
- **Eikosany** = 6 factors choose 3 = 20 pitches. The "20-tone".
- **Pentadekany** = 6 factors choose 2 (or 4) = 15 pitches.

The resulting scales have the property that *every* pitch is connected to several
others by the same set of just intervals — they are maximally consonant for their
size. The Hexany in particular is a remarkably musical 6-pitch set that fits a
hexagonal pad layout perfectly.

**Hexany construction (factors 1, 3, 5, 7):**
All pairs from {1, 3, 5, 7}:
```
products = [1*3, 1*5, 1*7, 3*5, 3*7, 5*7] = [3, 5, 7, 15, 21, 35]
```
Reduce to one octave by dividing by powers of 2 until in [1, 2):
```
3  → 3/2  (within octave)
5  → 5/4  (5 → 5/2 → 5/4)
7  → 7/4  (7 → 7/2 → 7/4)
15 → 15/8 (within octave)
21 → 21/16 (21 → 21/2 → 21/4 → 21/8 → 21/16)
35 → 35/32 (35 → 35/2 → 35/4 → 35/8 → 35/16 → 35/32)
```
Sorted ascending Hexany [1,3,5,7]:
```
[35/32, 5/4, 21/16, 3/2, 7/4, 15/8]   // ratios
[155,   386,  471,   702, 969, 1088]  // cents
```
Six pitches, all within one octave, all consonant relationships between any two.

**Other useful Hexanies:**
- `[1, 3, 5, 9]` — 5-limit only, brighter, more familiar
- `[1, 3, 7, 9]` — 7-limit, omits 5-limit thirds, "bluesy"
- `[1, 5, 7, 9]` — emphasises the harmonic 7th, dark
- `[1, 3, 5, 11]` — 11-limit, neutral character

**Dekany construction (factors 1, 3, 5, 7, 9, choose 2):**
```
[1*3, 1*5, 1*7, 1*9, 3*5, 3*7, 3*9, 5*7, 5*9, 7*9]
= [3, 5, 7, 9, 15, 21, 27, 35, 45, 63]
```
After octave reduction and sorting: 10 pitches per octave with a denser web of
just relationships than the Hexany.

**Eikosany (factors 1, 3, 5, 7, 9, 11, choose 3):**
20 pitches per octave. The largest CPS that still fits comfortably on a sequencer
grid (e.g. 4 lanes × 5 columns, or two octaves of 10 pads). Wilson's most
musically rich CPS — recommended for melodic content rather than drums alone.

**Frequency formula (general CPS with k-of-n factors):**
```swift
// At init: enumerate all C(n,k) combinations of factors
// For each: compute product, divide by 2 until in [1, 2)
// Sort ascending → ratios[]
// Then:
freq(degree) = referenceFreq * ratios[degree mod count] * pow(2.0, floor(Double(degree)/Double(count)))
```

**Parameters (5):**
| Parameter      | Range          | Default | Description                              |
|----------------|----------------|---------|------------------------------------------|
| cpsType        | 0–3            | 0       | 0=Hexany, 1=Dekany (2-of-5), 2=Eikosany, 3=Custom |
| factors        | (array of Int) | [1,3,5,7] | Factor set (4–6 small integers)        |
| chooseK        | 2–3            | 2       | How many factors per combination         |
| referenceFreq  | 20–4000        | 261.63  | Frequency of 1/1 (Hz)                    |
| octaveOffset   | -3–3           | 0       | Transpose by N octaves (integer)         |

**Swift notes:**
- Combination enumeration: simple recursive function or use Swift's `Array.combinations`
  via an extension. At maximum (Eikosany: 6 choose 3 = 20) this is trivially cheap;
  compute once at init and store the sorted ratio table.
- Enforce `factors.count >= chooseK` and `factors.count <= 7` (above 7 the count
  explodes: 7 choose 3 = 35, 8 choose 4 = 70).
- Hexany pad mapping: lay out the 6 pitches on a hexagonal pad arrangement so that
  adjacent pads are connected by the same just interval. The 4-factor Hexany has a
  natural hexagonal symmetry (it's an octahedron in 4D, which projects to a hexagon
  when viewed along its long axis). This is the geometric reason hex pad layouts
  feel right with Hexany tuning.
- Combination with Modal engine: assign each pad a degree of the Hexany; the Modal
  engine's mode ratios stay fixed (use any preset), so each pad becomes a struck
  object at a different fundamental but with consistent timbre. This gives you a
  "tuned percussion ensemble" with strict 7-limit JI — closest you can get to a
  digital Cloud Chamber Bowls.

**Why CPS is special for your project:** the Hexany's 6 pitches map naturally onto
6 drum pads. The Dekany's 10 onto 2×5 grids. The Eikosany onto 4×5 or 5×4. Most
other tuning systems require you to *choose* which N pitches from a larger set to
expose — CPS gives you a self-contained, geometrically complete set at exactly the
size you need.

---

### 4. Carlos Non-Octave Scales -- Alpha, Beta, Gamma

**Technique:** Wendy Carlos derived three scales by numerically optimising
consonance against a target set of just intervals (3/2, 5/4, 6/5) without requiring
the scale to repeat at the octave. The result: scales whose step sizes are *not*
divisors of 1200 cents. Carlos Alpha (78.0 cents) divides the octave into ~15.385
steps; the octave itself is not a member of the scale.

This produces a permanent sense of harmonic drift — there is no octave equivalence,
so a melody played up "an octave" lands on a slightly different pitch class. On
sustained or resonant material this is unsettling and beautiful; on rapid percussive
material it reads as exotic but coherent.

**The three scales:**

| Scale | Step size (cents) | "Octave" approximation | Optimised for |
|-------|-------------------|-------------------------|---------------|
| Alpha | 78.0              | 1170 cents (15 steps, -30¢ flat) | 3/2, 5/4, 6/5 |
| Beta  | 63.8              | 1212 cents (19 steps, +12¢ sharp) | 3/2, 5/4, 6/5 |
| Gamma | 35.1              | 1192.5 cents (34 steps, ~-7¢) | 3/2, 5/4 (very precise) |

Gamma at 35.1 cents is so fine-grained it functions almost as a continuous pitch
space; Alpha at 78 cents is a usable melodic scale; Beta is between them.

**Frequency formula:**
```
freq(degree) = referenceFreq * pow(2.0, Double(degree) * stepCents / 1200.0)
```

**Parameters (3):**
| Parameter      | Range     | Default | Description                              |
|----------------|-----------|---------|------------------------------------------|
| carlosScale    | 0–2       | 0       | 0=Alpha, 1=Beta, 2=Gamma (integer)       |
| referenceFreq  | 20–4000   | 261.63  | Frequency of degree 0 (Hz)               |
| stepCents      | 30–100    | 78.0    | Override step size (custom mode)         |

**Swift notes:**
- `degreesPerOctave` returns nil for Carlos scales — explicitly model the absence
  of octave equivalence in the protocol. Code that assumes octave wrapping (e.g. a
  pad layout that says "this row is one octave higher") needs to handle nil.
- For sequencer use, Carlos scales work best in melodic lanes (lead, bass) rather
  than percussion. On drums they produce a strange "drifting tuned floor" that can
  be musically powerful or just confusing depending on context.
- Gamma's 35.1 cent step is below most listeners' melodic discrimination threshold
  for fast sequences — at high tempo Gamma sounds essentially like a pitch glide.
  Slow it down and the scale degrees become individually perceptible.

---

### 5. Xenakis Sieves -- Number-Theoretic Pitch and Rhythm Generation

**Technique:** Iannis Xenakis's *sieve theory* (Formalized Music, 1971) generates
discrete sets from arithmetic progressions using boolean operations. A "module" is
a pair `(M, I)` denoting "multiples of M offset by I", or equivalently `{ n : n ≡ I
mod M }`. Sieves combine modules via union (∪), intersection (∩), and complement
(¬). The resulting set of integers can be interpreted in two ways:

1. **As a pitch scale:** integers index degrees of a chromatic supergrid (e.g.
   72-EDO at 16.67¢ resolution, the standard Xenakis grid).
2. **As a rhythm:** integers index pulses on a discrete time grid (`step_ms` apart).

Critically, **the same sieve formula generates both**. A sieve like
`(3,0) ∪ (4,1)` produces integers {0, 1, 3, 5, 6, 9, 12, 13, 15, ...} — these
become both the active pitch degrees of a scale *and* the active steps of a rhythm.
This is a genuinely unifying formalism: pitch and rhythm are the same data structure
read at different rates.

**Sieve grammar:**
```
module     := "(" Int "," Int ")"           // e.g. (5, 2)
expression := module
            | expression "∪" expression       // union
            | expression "∩" expression       // intersection
            | "¬" expression                  // complement
            | "(" expression ")"
```

A sieve evaluates to a `Set<Int>` over a chosen domain (e.g. integers 0..<120 for
a 10-octave chromatic span at 12-TET, or 0..<72 for one octave at 72-EDO).

**Example sieves from Xenakis's published work:**

*Nomos Alpha* sieve (simplified):
```
((3,0) ∪ (4,1) ∪ (4,2)) ∩ ¬(7,3)
```
Generates an asymmetric pitch set with no period shorter than LCM(3,4,7) = 84 steps —
the longest non-repeating cycle of these moduli.

*Jonchaies* sieve (Javanese-inspired):
```
(11,0) ∪ (11,2) ∪ (11,4) ∪ (11,6) ∪ (11,9)
```
Five pitches per 11-step period — a pelog-flavoured non-equal heptatonic.

**Pitch interpretation:**
Choose a chromatic supergrid (typically N-TET for some N). Each integer in the
sieve's evaluation is a degree of that grid. For a sieve evaluated over 0..<72
on a 72-EDO supergrid:
```
sieveDegrees = sieve.evaluate(domain: 0..<72)  // → e.g. [0, 3, 4, 7, 8, 12, 15, ...]
freq(degreeIndex) = referenceFreq * pow(2.0, Double(sieveDegrees[degreeIndex]) / 72.0)
```

**Rhythm interpretation:**
On a `nSteps` step grid, the sieve marks active steps:
```swift
func sieveAsRhythm(sieve: Sieve, nSteps: Int) -> [Bool] {
    let active = Set(sieve.evaluate(domain: 0..<nSteps))
    return (0..<nSteps).map { active.contains($0) }
}
```
This conforms to your existing `RhythmGenerator` protocol — one new generator,
zero changes to the sequencer integration code.

**Parameters (4 + sieve expression):**
| Parameter      | Range          | Default | Description                              |
|----------------|----------------|---------|------------------------------------------|
| chromaSupergrid| 12 / 24 / 41 / 53 / 72 | 72 | Chromatic resolution N for pitch interp. |
| referenceFreq  | 20–4000        | 261.63  | Frequency at sieve degree 0 (Hz)         |
| sieveExpr      | (string/AST)   | "(3,0)∪(4,1)" | Sieve expression                   |
| domainSize     | 12–144         | 72      | Range over which to evaluate (1 octave or more) |

**Swift notes:**
- Represent a sieve as an algebraic data type (enum with associated values) rather
  than a parsed string, so it can be constructed and evaluated without a parser:
  ```swift
  indirect enum Sieve {
      case module(modulus: Int, residue: Int)
      case union(Sieve, Sieve)
      case intersection(Sieve, Sieve)
      case complement(Sieve)

      func evaluate(domain: Range<Int>) -> [Int] {
          switch self {
          case .module(let m, let i):
              return domain.filter { $0 % m == ((i % m) + m) % m }
          case .union(let a, let b):
              return Array(Set(a.evaluate(domain: domain)).union(b.evaluate(domain: domain))).sorted()
          case .intersection(let a, let b):
              return Array(Set(a.evaluate(domain: domain)).intersection(b.evaluate(domain: domain))).sorted()
          case .complement(let s):
              let inner = Set(s.evaluate(domain: domain))
              return domain.filter { !inner.contains($0) }
          }
      }
  }
  ```
- A textual parser (`(3,0) U (4,1) - (7,3)`) can be added for power users but is not
  required for the core implementation.
- The 72-EDO supergrid is Xenakis's standard choice — it captures 12-TET (every 6th
  degree), 24-TET quarter-tones (every 3rd), and reasonable approximations to 5-, 7-,
  and 11-limit JI in a single unified grid. Recommended default.
- For melodic lanes: precompute the sieve's degree list once when `sieveExpr` changes;
  the lane's `pitchDegree` indexes into this list.
- For rhythm lanes: precompute the boolean array once per `nSteps` change; this slots
  directly into the existing `RhythmGenerator` protocol (returning `[Bool]`).
- **The unifying move:** a single `Sieve` instance can be installed on both a pitch
  lane and a rhythm lane simultaneously. Mutating the sieve updates both. This is
  the cleanest expression of Xenakis's philosophy in code — pitch and rhythm as one
  formal object.

**Implementation pattern in the sequencer:**
```swift
class XenakisLane {
    var sieve: Sieve
    var nSteps: Int
    var supergrid: Int   // 72 by default

    var rhythm: [Bool] {
        let active = Set(sieve.evaluate(domain: 0..<nSteps))
        return (0..<nSteps).map { active.contains($0) }
    }

    var pitchDegrees: [Int] {
        sieve.evaluate(domain: 0..<supergrid)
    }

    func frequency(forStep step: Int, lane: TuningSystem) -> Double? {
        guard rhythm[step] else { return nil }   // step inactive
        let activeStepIndex = (0..<step).filter { rhythm[$0] }.count
        let pitchDegree = pitchDegrees[activeStepIndex % pitchDegrees.count]
        return lane.referenceFreq * pow(2.0, Double(pitchDegree) / Double(supergrid))
    }
}
```
The `n`-th active step in the rhythm plays the `n`-th pitch degree of the sieve.
Pitch and rhythm advance in lockstep through the same generated sequence.

---

### 6. Harmonic / Subharmonic Series

**Technique:** Direct use of the harmonic series (1, 2, 3, 4, 5, ... as integer
multiples of a fundamental) or its inverse, the subharmonic series (1, 1/2, 1/3,
1/4, ... ). The harmonic series is what every periodic acoustic source naturally
generates; using it as a *scale* means the available pitches are exactly the partials
of a single low fundamental. The subharmonic series is its mirror image — the pitches
a string would produce if it could vibrate at integer fractions of its fundamental
(physically rare; mathematically clean).

Partch built much of his theory around harmonic and subharmonic chord-tones (his
*Otonalities* and *Utonalities*). The harmonic series gives a "bright, opening,
ascending" character; the subharmonic series gives "dark, closing, descending".

**Frequency formulas:**
```
// Harmonic (degree 0 = fundamental, degree 1 = 2nd harmonic, ...)
freq(degree) = referenceFreq * Double(degree + 1)

// Subharmonic (degree 0 = fundamental, degree 1 = octave below, ...)
freq(degree) = referenceFreq / Double(degree + 1)
```

Note that both series cover an extreme pitch range very quickly: 16 harmonics span
4 octaves (1× → 16×). For a finite pad layout, restrict to a useful subrange (e.g.
harmonics 4–16 = the audible "harmonic chord" used in spectral music).

**Octave-reduced variants:**
Often more useful for melodic pad layouts: take each harmonic and divide by powers
of 2 until it falls in [1, 2). The result is a JI scale with all pitches in one octave:
```
harmonics 1..16 octave-reduced (sorted):
[1/1, 17/16, 9/8, 19/16, 5/4, 21/16, 11/8, 23/16, 3/2, 13/8, 27/16, 7/4, 29/16, 15/8, 31/16]
```
This is sometimes called the *Mode of the 16th harmonic* (Partch's "Otonality on 1").

**Parameters (4):**
| Parameter      | Range     | Default | Description                              |
|----------------|-----------|---------|------------------------------------------|
| seriesType     | 0–3       | 0       | 0=harmonic, 1=subharmonic, 2=otonality, 3=utonality |
| referenceFreq  | 20–4000   | 65.41   | Fundamental (Hz). Default = C2 (low!)    |
| startHarmonic  | 1–32      | 1       | Lowest harmonic to expose                |
| endHarmonic    | 2–64      | 16      | Highest harmonic to expose               |

Otonality / Utonality (Partch terms) refer to the octave-reduced versions:
otonality is `n/m` for ascending `n`; utonality is `m/n` for the mirror image
(`1/1, 16/15, 8/7, ...`). Mathematically: utonality of N = the inversion of the
otonality of N around 1/1.

**Swift notes:**
- `referenceFreq` for harmonic-series mode should be set quite low (40–80 Hz) so
  that the higher harmonics fall in the audible range. C2 (65.41 Hz) is a good
  default; harmonic 16 = 1046 Hz (C6).
- For drum machine use: the 4th–16th harmonics (octave-reduced) make a striking
  scale — strongly consonant, no fifths shorter than 3/2, characteristic "bright"
  harmonic-series colour. Pair with Modal engine (Bell preset) for a Cloud Chamber
  Bowls / Tuned Tubular Bell ensemble.
- Subharmonic series sounds much darker than harmonic series even at the same
  fundamental — the ear interprets harmonic ratios as ascending consonance and
  subharmonic ratios as something stranger, almost "shadow" pitches.

---

## Common Tuning Patterns Across All Systems

### Reference pitch and transposition

All systems share `referenceFreq`, the frequency of degree 0. A separate
`globalTranspose` parameter (in semitones, 12-TET-equivalent) can shift any tuning
up or down without changing its internal structure:

```swift
class TuningHost {
    var tuning: TuningSystem
    var globalTransposeSemitones: Double = 0.0

    func frequency(forDegree degree: Int) -> Double {
        let baseFreq = tuning.frequency(forDegree: degree)
        return baseFreq * pow(2.0, globalTransposeSemitones / 12.0)
    }
}
```

This lets a 19-TET sequence be transposed up "a fifth" (7 semitones) for layering
purposes without retuning the scale itself — the scale's internal logic stays in
19-TET, but its absolute pitches shift.

### Per-engine tuning override

Each engine instance should hold a `TuningSystem` reference (default: shared global
tuning). Allowing per-engine override means a kick drum can be in 12-TET while
melodic lanes use Hexany — no DSP changes, just a different tuning lookup.

### Polyphonic voice allocation

When a tuning system has fewer pitches per octave than the chromatic input expects
(e.g. Hexany has 6 vs. 12), map incoming chromatic notes via:
```swift
func mapChromaticToScale(chromaticNote: Int, scaleSize: Int) -> Int {
    // e.g. round to nearest scale degree, or wrap modulo scaleSize
    return chromaticNote * scaleSize / 12
}
```
For drum-pad triggering: bind pads directly to scale degrees rather than chromatic
notes — much more musically sensible.

### Caching frequency tables

Computing `pow(2.0, ...)` per render call is fast but unnecessary. Cache a frequency
lookup table per tuning instance:
```swift
class TuningCache {
    private var table: [Double] = []
    private var minDegree: Int = -36
    private var maxDegree: Int = 36

    init(tuning: TuningSystem) {
        table = (minDegree...maxDegree).map { tuning.frequency(forDegree: $0) }
    }

    func frequency(forDegree degree: Int) -> Double {
        let clamped = max(minDegree, min(maxDegree, degree))
        return table[clamped - minDegree]
    }
}
```
Invalidate the cache when `referenceFreq` or any tuning-internal parameter changes.

---

## Implementation Priority

| Priority | System | Reason |
|----------|--------|--------|
| 1 | N-TET (Blackwood/Darreg) | Trivially cheap, broadest musical payoff; covers 19/22/24/31 in one implementation |
| 2 | Just Intonation Lattices | Required for Modal-engine character; ratio table + octave wrap is ~20 lines |
| 3 | Wilson CPS (Hexany/Dekany) | Maps directly to pad layouts; immediately rewarding on percussion |
| 4 | Harmonic/Subharmonic Series | Pairs with Modal engine for tuned-percussion-ensemble effect |
| 5 | Xenakis Sieves | Most complex (algebraic data type + dual interpretation); highest creative ceiling |
| 6 | Carlos Alpha/Beta/Gamma | One-line frequency formula but limited to specific musical contexts |

Build N-TET and JI Lattices first — together they cover ~80% of typical microtonal
use cases and require almost no new infrastructure. CPS adds the geometric/pad-
layout angle. Sieves are the most ambitious feature but also the most distinctive;
implement only after the simpler systems are in place and the `TuningSystem`
protocol has settled.

---

## Shared Architecture Notes

All tuning systems implement `TuningSystem`. The protocol is intentionally minimal:
the only required computation is `frequency(forDegree:)`. State is held in `var
referenceFreq` (settable) and any system-specific parameters set at init.

```swift
class HexanyTuning: TuningSystem {
    var referenceFreq: Double = 261.63
    let factors: [Int]
    let chooseK: Int
    private let ratios: [Double]   // computed at init, sorted ascending

    var name: String { "Hexany [\(factors.map(String.init).joined(separator: ","))]" }
    var degreesPerOctave: Int? { ratios.count }

    init(factors: [Int] = [1, 3, 5, 7], chooseK: Int = 2) {
        self.factors = factors
        self.chooseK = chooseK
        self.ratios = Self.computeCPSRatios(factors: factors, k: chooseK)
    }

    func frequency(forDegree degree: Int) -> Double {
        let n = ratios.count
        let octave = Int(floor(Double(degree) / Double(n)))
        let scaleIndex = ((degree % n) + n) % n
        return referenceFreq * ratios[scaleIndex] * pow(2.0, Double(octave))
    }

    func label(forDegree degree: Int) -> String {
        let n = ratios.count
        let scaleIndex = ((degree % n) + n) % n
        let cents = 1200.0 * log2(ratios[scaleIndex])
        return String(format: "%.0f¢", cents)
    }

    private static func computeCPSRatios(factors: [Int], k: Int) -> [Double] {
        // enumerate combinations, multiply, octave-reduce, sort, return
        // ... ~15 lines of code
        []
    }
}
```

**Sequencer integration point:** the sequencer holds a single `TuningSystem`
instance (or one per lane for advanced use). Each step's pitch is stored as an
integer `degree`; conversion to Hz happens at render time via
`tuning.frequency(forDegree: step.degree)`.

**Engine integration point:** each engine's frequency parameter (`base_freq`,
`osc_freq`, `car_freq` etc.) accepts an optional `tuningOverride: (TuningSystem,
Int)?`. If set, the engine uses `tuning.frequency(forDegree: degree)` instead of
the literal Hz value. This is non-breaking — engines without an override fall back
to the existing Hz parameter.

**Modal engine + tuned modes (the recommended showcase combination):**
```swift
modalEngine.params["base_freq"] = tuning.frequency(forDegree: padDegree)
modalEngine.params["preset"] = 4   // custom mode ratios
modalEngine.customRatios = tuning.ratios.map { $0 * harmonicFactor }
```
This pipes the tuning's ratios directly into the engine's mode structure, so both
the pitch *and* the timbral inharmonicity are derived from the same just-intonation
lattice. Closest digital equivalent to Partch's tuned-percussion ensemble.

Integer parameters (`divisions`, `cpsType`, `seriesType`, `chromaSupergrid`) follow
the project convention: passed as `Double`, cast inside with `Int(params["key"] ??
defaultValue)`.

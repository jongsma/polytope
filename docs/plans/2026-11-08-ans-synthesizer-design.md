# ANS -- Murzin's Photo-Optical Synthesizer, and an ANS Engine for Polytope

Reference and design proposal. Part A is a researched account of the instrument
(history, mechanism, sound, relatives, emulations); Part B proposes how to
emulate it as a new streamed engine in Polytope (codebase GroovyBox, render core
GroovyDSP). Part A paraphrases its sources and marks every disagreement and every
inference; Part B follows the conventions of `docs/engines/SYNTH_ENGINES.md`
and `CLAUDE.md`, and references real names from
`GroovyDSP.h`, `EngineTable.h` and `DSPCore.h`. Nothing in Part B is implemented.

Vocabulary used throughout: a **disc** is one of the rotating optical tone
generators; a **track** is one concentric sine phonogram on a disc (one pitch); a
**row** is the same pitch seen on the score (720 rows, one per track); the
**plate** (also "score" or "coding field") is the glass sheet the composer
scratches; a **column** is one time slice of the plate as the emulation stores
it.

---

## Part A: The instrument

### A1. Short history

- **1938: the idea.** Evgeny (Yevgeny) Alexandrovich Murzin (1914-1970), a civil
  engineering graduate who became a military engineer, proposed a
  "photoelectric music synthesizer" to the Moscow Conservatory in 1938; the
  acoustics lab head Nikolai Garbuzov sent him to Boris Yankovsky, the Soviet
  drawn-sound pioneer, who doubted it could be built but praised it
  (Dmitryukova; Snob; Habr 2025). Yankovsky is also credited with suggesting
  the 72-step octave (Habr 2025; unverified elsewhere).
- **The war and after.** Murzin joined the Artillery Academy in 1941 and
  developed anti-aircraft fire-control equipment; after the war he worked on
  military guidance systems and, in 1951, led the "Yasen-2" complex. He built
  the synthesizer privately, at home, in his spare time, over roughly a decade
  (Wikipedia Murzin; 120 Years; Snob). The first optical disc alone reportedly
  took more than three years to make (Habr 2025).
- **1957: patent.** Soviet author's certificate No. 118695, "Photoelectric
  Music Synthesizer", published 24 June 1957 (Wikipedia ANS; Dmitryukova gives
  1957 for the certificate).
- **1958: the preliminary instrument.** Most sources date the first working
  instrument to 1958 (120 Years; Rovner; Warmplace; CDM; Age of Audio). The
  first ANS compositions were exhibited in London and Paris in 1958
  (120 Years). The machine was installed at the Scriabin Museum in Moscow in
  1959 (Dmitryukova; Rovner) and won a gold medal at VDNKh in 1962
  (Dmitryukova).
- **1964: the final instrument.** A second, improved ANS was built; Rovner
  dates the "final version" to 1964, and Dmitryukova records a second unit
  travelling to a half-year trade exhibition in Genoa in 1964. Habr 2025 calls
  the 1964 machine the only industrially built unit and separately describes
  a "late-1960s second version" rebuilt from parts of the first; see A7 for the
  disagreement about how many ANS existed.
- **1966/1967: the studio.** The Moscow Experimental Studio of Electronic
  Music was set up around the ANS in the Scriabin Museum building, under the
  state label Melodiya, with Murzin as director. Rovner and Habr 2025 give
  1966; Snob and The Arts Desk give 1967; 120 Years says the move to the
  Scriabin Museum in 1960 formed the basis of the studio. Habr 2025 gives a
  staff of 23 and a self-financing structure. Murzin presented the studio at
  the 1968 electronic music congress in Florence (Dmitryukova).
- **1970: Murzin dies** (27 February 1970). The studio continued under his
  deputy Mark Malkov (Snob) and closed in 1975 (Rovner; SRF).
- **After the studio.** The instrument went to the basement of Moscow State
  University, where Stanislav Kreichi used it for speech-synthesis research,
  which is what saved it from being scrapped (Dmitryukova; Wikipedia ANS). It
  moved to the Theremin Center at the Moscow Conservatory in 2004/2005 and,
  at the end of 2007, into the Glinka State Central Museum of Musical Culture
  (now the Russian National Museum of Music), where it stands on the first
  floor (Dmitryukova; Rovner; SRF 2014).
- **Name.** "ANS" are the initials of Alexander Nikolayevich Scriabin
  (1872-1915), the composer whose colour-sound theories inspired Murzin
  (Wikipedia ANS; RBMA; 120 Years).

### A2. Composers, films, records

**Composers.** Permanent studio composers in the 1960s were Eduard Artemyev,
Alexander Nemtin and Stanislav Kreichi; Alfred Schnittke ("Stream" / "Potok"),
Edison Denisov ("Birds Singing") and Sofia Gubaidulina ("Vivente - Non
Vivente") each made one ANS work; Andrei Volkonsky, Oleg Buloshkin, Sandor
Kallos, Pyotr Meshchaninov, Nikolsky and Vladimir Martynov also used it
(Dmitryukova; Rovner; Habr 2025). Shostakovich, Boulez and Nono visited
(Dmitryukova). Schnittke is said to have spent a year on his one piece
(Brainwashed).

**Film.** Artemyev's score for Tarkovsky's *Solaris* (1972) is the canonical
ANS soundtrack (every source). Several secondary sources also credit the ANS
in *Mirror* (1975) and *Stalker* (1979) (RBMA; SRF; Snob; The Arts Desk;
Warmplace), but a study of Artemyev's working methods states that by *Stalker*
he had moved to the EMS Synthi 100, processing a tar and a flute through it,
and names no instrument for *Mirror* (EEFB). Treat "ANS in *Mirror* and
*Stalker*" as unverified; the Synthi 100 is documented for *Stalker*. The
first ANS film score was the short *Into Space* / *Cosmos* (1961) by Artemyev
and Kreichi, made for exhibitions in London and Paris; Russian sources also
list *The Diamond Arm*, the *Mowgli* cartoons, *Liberation* and *Siberiade*
among films that used ANS sound (Dmitryukova; Habr 2025; SRF).

**Records.** The first LP, *Electronic Music* / *ANS* (Melodiya, 1969, reissued
1970), carried the *Cosmos* music; *Musical Offering* (Melodiya C60 30721 000,
1990; recordings from about 1971) collects Artemyev ("Mosaic", "Twelve Looks
at the World of Sound"), Buloshkin ("Sacrament"), Denisov, Gubaidulina and
Schnittke, and was reissued by Cold Spring (CSR326CD) in 2024 (Wikipedia ANS;
The Arts Desk; Sound Projector 2024). Kreichi's *ANSiana* and *Voices and
Movement* are on Electroshock Records (Wikipedia ANS).

**Coil.** The British group Coil recorded on the ANS in Moscow in 2002, with
only a few days on the machine; rather than compose, they scratched sigils
onto the plates (Boing Boing; Brainwashed). *ANS* (Eskaton, May 2003, 500
copies, sold at Mutek Montreal) was expanded into the four-disc *CoilANS* box
(Threshold House, September 2004: three CDs totalling about three hours plus a
DVD of Peter Christopherson animations) (Wikipedia ANS album). A review
describes the result as high sine tones over faint AC hum, with pulsations,
clicks and whirrs, and the machine as neglected and badly in need of an
overhaul (Brainwashed). The liner notes' figure of "800 oscillators" is wrong;
the instrument has 720 tracks.

**Later artists.** T.A.G.C. (1996), Zweizz (2007), Carsten Nicolai's "ANS (For
Evgeny Murzin)" recorded live at the Theremin Center (2010), and Bad Sector
(Wikipedia ANS; Age of Audio). A concert for Murzin's 95th birthday on
21 October 2009 included a demonstration of the ANS reproducing a drawing
(Synthtopia 2009).

**Stanislav Kreichi** (1936-2021), Murzin's assistant from 1961, remained the
instrument's custodian and only fluent operator; he composed *Variations*
(1987), *Rorschach Rhapsody* (1991-92), *The Signs of the Zodiac* (1993) and
*ANSiana* (2000, revised 2014) on it, and demonstrated it at the Glinka Museum
in 2014 (120 Years; Rovner; SRF; Slipped Disc).

### A3. Mechanism

The ANS has three stages: a bank of optical tone generators, a scratched glass
score that masks their light, and a bank of photocell channels that turns the
light that gets through back into sound. Pitch is fixed by the generators;
the score only decides which pitches sound, when, and how loud.

#### A3.1 The tone generators: five glass discs

- **Count and layout.** The final instrument has five glass discs, each
  carrying 144 concentric optical tracks, for 720 tracks in all (Wikipedia
  ANS; 120 Years; Monoskop; Synthtopia). Each disc covers two octaves
  (Dmitryukova: "144 sine waves, which equals two octaves"; Rovner, for the
  preliminary model). Tracks nearer the disc centre are lower in pitch
  (120 Years).
- **What is on a track.** Each track is a photographic sine-wave phonogram,
  a band of varying optical density, made with the optical-soundtrack method
  of sound film; the discs are glass photographic plates with an emulsion
  coating, exposed on a special machine Murzin built (Habr 2025; SRF: "five
  round discs made from photographic plates"). Dmitryukova and 120 Years call
  the waveforms hand-drawn, which fits the usual drawn-sound workflow of
  drawing large and reducing photographically; the exact process is not
  described in any source consulted (unverified).
- **Tuning.** Adjacent tracks differ by 1/72 of an octave (16.67 cents, a
  sixth of a semitone), so the 720 tracks span ten octaves (Wikipedia ANS;
  Age of Audio; EEFB). 72-EDO contains 12-EDO as a subset (six steps per
  semitone), approximates the 7th harmonic within -2.2 cents and the 11th
  within -1.3 cents, and was used by Haba, Wyschnegradsky, Xenakis, Sims,
  Maneri and a Soviet school including Volkonsky and Artemyev (Wikipedia
  72-EDO).
- **Range and speeds (Rovner 2015, the only source with numbers):**

| Model | Discs | Tones | Range | Octaves | Disc speeds (rev/s) | Disc diameter | Track width |
|-------|-------|-------|-------|---------|----------------------|---------------|-------------|
| Preliminary (1958) | 4 | 576 | 42 - 10,800 Hz | 8 | 12, 3, 3/4, 3/16 | 120-130 mm | 0.31 mm |
| Final (1964) | 5 | 720 | 21 - 21,600 Hz | 10 | 24, 6, "4/4", 6/16, 6/64 | not stated | not stated |

  The speeds step by a factor of 4, which is exactly two octaves, so the
  "4/4" in the final list is almost certainly a typographical error for 6/4
  (1.5 rev/s); the consistent series is 24, 6, 1.5, 0.375, 0.09375 rev/s.
  Other sources round the range to 20 Hz - 20 kHz (Dmitryukova; Habr 2025).
- **Pitch from rotation (inference).** A track with n complete sine cycles
  around its circumference, on a disc turning at R rev/s, produces n x R Hz.
  With a factor of 4 between disc speeds and two octaves per disc, every disc
  can carry the same 144 cycle counts, spanning a factor of 4 in n. The final
  model's limits (21 Hz at 0.09375 rev/s, 21.6 kHz at 24 rev/s) both give
  n = 224...900, so the plausible design is five identical discs with
  n from about 225 to 900 cycles per revolution, at five speeds. Because n
  must be a whole number, the pitches are 72-EDO only to within the rounding
  of n: the worst error is half a cycle at n = 225, about 3.8 cents, and
  under 1 cent at n = 900. No source states the cycle counts or whether the
  discs are identical; this paragraph is a derivation, not a fact.
- **A further inference about the geometry.** If the track radius grows in
  proportion to n (the lowest track at a quarter of the radius of the
  highest, 144 tracks of 0.31 mm filling about 45 mm of radius on a 125 mm
  disc), the spatial wavelength along every track is the same, about 0.42 mm,
  and a fixed reading aperture then has the same high-frequency loss on
  every track. This fits the dimensions given but is unverified.
- **Light.** Each disc has its own 12 V projection lamp; the lamps are
  switched by a foot pedal (Habr 2025). Light through the discs is focused by
  optics onto the back of the score as 720 modulated beams, one per track,
  stacked vertically from low (bottom) to high (top) (Age of Audio; SRF;
  Monoskop). The projected pitch axis is 720 mm tall, 1 mm per track
  (Habr 2025).
- **Drive.** The five discs turn together from one motor through a gearbox
  (SRF: "the discs turn together"; Habr 2025: motor and reducer).

#### A3.2 The score: a scratched plate

- A glass plate, 7 mm thick, coated with an opaque, non-drying black mastic
  (Habr 2025 gives the recipe: a bitumen waterproofing paste, black toner and
  machine oil, thinned with white spirit). Time runs left to right, pitch
  bottom to top on a logarithmic (72-EDO) axis (Wikipedia ANS; 120 Years).
- The composer scratches the mastic away with any pointed tool to let light
  through; an error is fixed by smearing mastic back (120 Years; Habr 2025).
  Artemyev is described as carving points and lines into the glass (EEFB).
- Reading the score: the length of a scratch sets the note's duration, its
  vertical position the pitch, its width the loudness; a wider scratch lights
  several adjacent tracks at once and turns a tone into a cluster, and a tall
  vertical scratch gives noise, since it sounds every tone in its height
  (Dmitryukova; 120 Years: a vertical scratch produces white noise;
  Habr 2025: thin lines pure tones, wide lines bass noise).
- The plate sits in a metal frame moved past the reading optics by a rack and
  pinion with a friction clutch; a lever sets speed and direction, and with
  the motor off a hand crank moves it. Speed is adjustable down to a full
  stop and controls duration only, never pitch; Wikipedia calls the drive a
  stepped geared motor (Wikipedia ANS; 120 Years; Habr 2025). No source gives
  the speed range in mm/s (unverified).
- A "coder" attachment, a movable pitch and timbre template that runs on a
  piano-style scale, plus a duration drum synchronised to the plate, helped
  enter conventional melodies and control overtones (Dmitryukova; Habr 2025).

#### A3.3 The readout: 20 channels

- Behind the plate, the 720 mm pitch axis is divided into 20 zones of 36 mm
  (36 tracks, half an octave each); a system of 20 flat lenses focuses each
  zone onto one photocell (Habr 2025, after Anfilov). The photocells are
  FEU-2 photomultiplier tubes, each followed by a valve preamplifier inside
  the reading unit (Habr 2025).
- Each of the 20 channels has its own amplifier, a bandpass filter half an
  octave wide (a twin-T RC bridge in the feedback loop, matched to the zone's
  half-octave of tracks, to reject optical noise), a gain trim, a switchable
  preamplifier and a dynamics unit with an expander mode and a "liveliness"
  modulation (Habr 2025). Wikipedia describes the same as 20 photocells
  feeding 20 amplifiers and bandpass filters, each with a gain control,
  working as a ten-octave equaliser with two controls per octave; Monoskop
  says the amplifiers have dB trim switches.
- The 20 channel outputs are summed, amplified and sent to a loudspeaker
  (Age of Audio; Habr 2025). The instrument is fully polyphonic: all 720
  pitches can sound at once (Wikipedia ANS; 120 Years).
- Photocell count: Wikipedia, 120 Years and Habr 2025 agree on 20. No source
  consulted gives a different number; the "800 oscillators" in the Coil notes
  is a mistake about the tracks, not the cells.

### A4. What it sounds like, and why

Documented descriptions, from people who heard or used it:

- Pure sine tones, combined additively; a thin scratch is nearly a pure tone,
  a wider one a cluster, a vertical one noise; all discs lit together sound
  close to white noise (Dmitryukova; Habr 2025; 120 Years).
- Microtonal, sliding, "eerie and alien" harmonies that ignore 12-tone scales
  (RBMA); sweeping, swooping cries and unpredictable gestures (CDM); cold,
  distant, vapour- and nebula-like textures without melody or rhythm (Sound
  Projector 2024); Virtual ANS reviewers describe dense clusters and fuzzy
  microtonal "cones" against sharper lines (Sound on Sound 2013).
- Coil's recordings show faint AC hum, pulsations, throbs, clicks and whirrs
  under the sine tones (Brainwashed).
- The instrument is slow and obstinate to work with; Coil note that
  connecting marks to sounds takes considerable practice (Brainwashed; Sound
  Projector 2024).

Mechanisms behind those descriptions, from the physics of the machine (these
are reasoned, not reported, unless a source is named):

- **72-EDO clusters beat.** Adjacent tracks differ by 16.67 cents, so two
  neighbouring lit rows at 440 Hz beat at about 4.3 Hz, a wide scratch lights
  a band of rows whose mutual beats form a slowly churning texture, and a
  scratch many rows tall approaches noise. The beats are the ANS's
  characteristic "liveliness".
- **Unipolar light and AC coupling.** A sine phonogram modulates light
  between dark and clear; the photocurrent is `0.5 + 0.5 sin(...)` per lit
  track, never negative. The AC-coupled channel amplifiers remove the mean,
  but every note that starts or stops changes the mean light in a step, which
  the coupling turns into a low thump. This fits the reported "throbs" and
  "pulsations".
- **Slit and scratch edges give the envelopes.** There is no envelope
  generator: a note's attack and release are the time its scratch edge takes
  to cross the reading slit at the current plate speed, convolved with the
  slit's own width. Slow scans give soft edges, fast scans clicks.
- **Film nonlinearity.** A photographic density track does not transmit light
  linearly with the intended waveform (film gamma), so each "pure" tone
  carries a little second and third harmonic. Sound-film practice treats this
  as the main distortion source of variable-density tracks (RCA 1932
  discusses variable-area tracks for exactly this reason).
- **Aperture loss.** A reading slit of finite width integrates over part of
  a cycle; the loss is `sinc(w / lambda)` for slit width `w` and spatial
  wavelength `lambda`. In sound film a 0.001-inch slit at 18 in/s passes
  6-7 kHz without undue loss and fails at about 18 kHz (RCA 1932). For the
  ANS no slit width is documented; if the spatial wavelength is the same on
  every track (A3.1 inference), the loss is a uniform level change rather
  than a treble roll-off.
- **Wow.** Any eccentricity of a disc or its mounting phase-modulates every
  track on that disc once per revolution: at the top disc's 24 rev/s this is
  a 24 Hz vibrato (audible as sidebands), on the bottom disc a 10.7 s slow
  wow. Gear and motor irregularities add common-mode drift to all five discs.
  Optical-disc instruments are notorious for this (the Optigan's "massive
  wow", RedShark), and Coil's "whirrs" may be it; no measurement of ANS wow
  exists (unverified).
- **Dust and scratches on the discs.** A speck on a track dims it once per
  revolution: a periodic click or dip at the disc's rotation rate, on that
  pitch only. Dust on the plate side is simply an unintended short note. Sound
  film suffers from dirt on the gate and emulsion build-up blocking the slit
  (RCA 1932).
- **Mastic leakage.** Where the mastic is thin, a little light from every
  track leaks through. Because the 720 tracks are spaced equally per octave
  with roughly equal amplitude, their sum has equal power per octave: the
  leakage floor is pink-noise-like rather than white (reasoned from
  Dmitryukova's "all discs together sound like white noise").
- **Hum.** Mains hum from the valve amplifiers and photomultiplier supplies
  (Brainwashed hears AC hum on the Coil recordings).

Condition today: the Glinka Museum unit is on display and was demonstrated in
2009 and 2014, but as of 2025 it cannot be fully played without repairs for
which no funding has been found, and the people who understood its
construction (Kreichi, Artemyev) have died (Habr 2025; SRF; Synthtopia 2009).
Brainwashed already called it neglected in 2004.

### A5. Relatives and prior art

- **Soviet drawn sound (1929-1930s).** Arseny Avraamov's hand-drawn
  "ornamental sound"; Nikolai Voinov's paper-cut-out sound; Evgeny Sholpo's
  Variophone (1930/31, Lenfilm, with Georgy Rimsky-Korsakov), which cut
  waveforms into rotating cardboard discs photographed onto 35 mm film; and
  Boris Yankovsky's spectral analysis and resynthesis with his Vibroexponator
  (patented 1932) and "timbrograms" (Smirnov, graphical sound page; Song of
  the Atom; The Arts Desk). Note that the Variophone was Sholpo's, not
  Yankovsky's. Yankovsky and Sholpo ran a Laboratory for Graphical Sound in
  Leningrad from about 1939 to 1950 (The Arts Desk). The ANS is the direct
  heir: it keeps the photographic sine phonogram but moves composition from
  drawing waveforms to drawing spectra.
- **Optical film sound (1920s on).** The ANS tracks are variable-density
  soundtracks bent into circles, read by the same exciter-lamp, slit and
  photocell chain as a projector sound head (RCA 1932; Wikipedia ANS).
- **Oramics (Daphne Oram, concept 1957, machine 1962).** Also drawn sound,
  but drawn control: ten synchronised strips of 35 mm film carry masks that
  modulate light onto photocells, steering pitch, envelope and vibrato of an
  electronic tone whose waveform comes from a drawn slide; monophonic, layered
  on tape (Wikipedia Oramics). Where the ANS draws the spectrum, Oramics draws
  the controls.
- **Optigan (Mattel, 1971-1976) and Orchestron (Vako, 1974).** Consumer
  keyboards playing 12-inch optical discs with 57 concentric tracks of
  recorded instruments, one photodiode per track, with a very limited
  frequency range and heavy wow (RedShark; The Arts Desk). Same physics,
  different purpose: samples rather than sines.
- **UPIC and MetaSynth.** Xenakis's UPIC (1977) draws arcs that control
  oscillators; MetaSynth (Eric Wenger, U&I Software, 1990s) turns each image
  pixel into an oscillator with brightness as amplitude and colour as pan, on
  a log axis with Scala tunings (Sound on Sound 2023). CDM notes that
  MetaSynth is in the ANS's debt, not the other way round.
- **Coagula (Rasmus Ekman, late 1990s), Photosounder (Michel Rouzic).**
  Image-to-sound tools; Coagula maps red and green to left and right sine
  banks on a linear or log axis (Burt 2000); Photosounder resynthesises
  images as spectrograms and can go both ways (MusicRadar 2013).
- **Virtual ANS (Alexander Zolotov, WarmPlace).** The reference simulation:
  every pixel of the vertical scan line is a sine generator whose volume is
  the pixel brightness; the project height is free (512-2000 px), the
  PhonoPaper export preset uses 720 rows over 8 octaves from 65.4 Hz; it
  imports PNG/JPEG/GIF and audio, exports WAV, and plays forwards, backwards
  and looped; version 3 (2019) added MIDI. Wikipedia dates the first release
  to 2007 and Age of Audio to 2013; the Sound on Sound review (December 2013)
  covers the iPad version (Warmplace manual; Sound on Sound 2013; Wikipedia
  ANS). Virtual ANS models the score but not the optics: no disc phases,
  wow, gamma, aperture or 20-channel readout.
- **MZ2SYNTH.** An open-source Fortran wavetable synthesizer with 720
  oscillators over 10 octaves reading a 720-row image (Wikipedia ANS).
- **PIXELSYNTH (Olivia Jack)** cites the ANS as its inspiration (Habr 2022).

### A6. Where sources disagree

| Topic | Versions | Sources |
|-------|----------|---------|
| Start of work | 1937; 1938 idea presented; 1939; 1946 building starts; c. 1948 | Wikipedia ANS (1937-1957); Dmitryukova, Snob, Habr (1938); RBMA (1939); Snob (1946); 120 Years (1948) |
| First instrument | 1957 (certificate, "first model"); 1958 (most); 1959 (installed at Scriabin Museum) | Dmitryukova, Habr 2025; 120 Years, Rovner, Warmplace; Dmitryukova, Rovner |
| Final instrument | 1964; "late 1960s" | Rovner, Dmitryukova (Genoa 1964); Habr 2025 |
| How many were built | one only (original destroyed, current unit improved); two; prototype + rebuilt second version + 1964 industrial unit | Wikipedia ANS, 120 Years, Age of Audio; RBMA; Habr 2025 |
| Discs / tones | 5 / 720 (final); 4 / 576 (preliminary, reported by Snob as the instrument) | all; Snob, Rovner |
| Range | 21-21,600 Hz; 20-20,000 Hz; "audible range" | Rovner; Dmitryukova, Habr 2025; 120 Years |
| Disc speeds | 24, 6, 4/4, 6/16, 6/64 rev/s (4/4 is probably 6/4) | Rovner only |
| How the discs were made | photographically with a purpose-built machine; "hand-drawn" | Habr 2025, SRF; Dmitryukova, 120 Years |
| Photocells | 20 (FEU-2 photomultipliers with 20 lenses); "a vertical bank" (no number) | Wikipedia, 120 Years, Habr 2025; Monoskop, Synthtopia |
| Studio founded | 1960 (basis); 1966; 1967 | 120 Years; Rovner, Habr 2025; Snob, The Arts Desk |
| Tarkovsky films | *Solaris* only documented; *Mirror* and *Stalker* claimed; *Stalker* on Synthi 100 | EEFB vs RBMA, SRF, Snob, Arts Desk |
| Virtual ANS first release | 2007; 2013 | Wikipedia ANS; Age of Audio |
| Current condition | demonstrated 2009, 2014; cannot be fully played (2025) | Synthtopia 2009, SRF; Habr 2025 |

Not found in any source consulted (unverified): the reading slit width, the
plate speed range in mm/s, measured wow, noise or distortion figures, the
phonogram cycle counts, and whether the five discs are identical.

---

## Part B: An ANS engine for Polytope

### B1. What the engine is

**Technique:** Additive resynthesis of a scratched score. A plate (user
material: a painted or imported image, an analysed sound, or a factory plate)
is a 720-row, 72-EDO grid of brightness against time. Each lit row drives one
of 720 fixed-pitch photo-optical sine tracks that live on five simulated
rotating discs. A reading slit moves across the plate at a speed derived from
the step grid, so the plate's length is a whole number of steps; the slit's
width gives every note its attack and release. The track pitches, their
imperfections (film gamma, aperture loss, disc wow and drift, dust, mastic
leakage, AC-coupling thumps) and the 20-channel readout are the model; the
plate is the sound.

Why it belongs in a drum machine: the ANS is a sequencer that happens to be
optical. A plate is a pattern of spectral events with no envelopes but the
slit, and 72-EDO clusters, noise bands and sweeps are the material of
percussion and texture as much as of melody. The user-material path it needs
(decode, analyse and build off-thread, hand an immutable asset to the audio
thread) is the same path any future sample-based engine will need.

**Signal chain (per voice):**
1. Plate reader: position advances at `columnsPerSample`; the current and next
   column's sparse lit-row lists give per-partial amplitude targets; a one-pole
   per-partial smoother with time constant `an_blur` x column time is the
   slit.
2. Disc model: five disc phases (shared wow and drift), each lit row a partial
   `table[frac(n_k * phi_d)]` with the row's cycle count `n_k` and its disc's
   phase `phi_d`; the table is a sine pre-shaped by film gamma; a per-partial
   aperture gain.
3. Sum of partials plus the DC term of the unipolar light, plus the leakage
   floor (pink noise) and dust dips, through the AC-coupling high-pass
   (`HighpassD`), the 20-channel tilt, then the output high-pass.
4. Normalise with the fixed per-voice calibration gain, then saturation
   (`saturate` with `an_drive`), as every other engine: normalise before
   saturation.

### B2. Physical model

#### B2.1 Disc phases and tracks

All 144 tracks of one disc share that disc's rotation phase. For disc `d`
with speed `R_d` rev/s (24, 6, 1.5, 0.375, 0.09375) and a track with `n_k`
cycles per revolution:

```
phi_d(t)        = frac(R_d * s_d(t) * t)              disc phase, 0 <= phi < 1
y_k(t)          = table[frac(n_k * phi_d(t))]          track output
f_k             = n_k * R_d                            nominal pitch, Hz
n_k             = round(n_0 * 2^((k mod 144) / 72))    integer cycle count, n_0 = 225
d(k)            = 4 - floor(k / 144)                   row k's disc (row 0 = lowest)
```

`s_d(t)` is the disc's speed factor (1 plus wow and drift, B2.4). The integer
rounding of `n_k` reproduces the instrument's built-in deviation from exact
72-EDO (up to 3.8 cents on the lowest rows of each disc, under 1 cent on the
highest), identical on all five discs because they are identical phonograms.
Row 0 of the model is 225 x 0.09375 = 21.09 Hz; row 719 is 900 x 24 =
21,600 Hz (the top rows above Nyquist at 44.1 kHz are not rendered).

Consequences the emulation keeps:

- **Correlated wow per disc, five independent discs.** Every lit row of one
  disc wobbles together; rows two octaves apart, on different discs, do not.
  A cluster that straddles a disc boundary (rows 143/144, 287/288, ...)
  detunes internally under wow, which the real instrument did too.
- **Precision.** `n_k * phi_d` has up to 10 integer bits; in float only 14
  fractional bits would remain, which is too coarse for a 2048-entry table.
  The design keeps each disc phase in `double` for dust timing and for
  starting a new partial (`frac(n_k * phi_d)` at the moment a row lights), but
  advances each active partial by its own wrapping `float` phase accumulator
  with increment `n_k * R_d * s_d / sr`, recomputed per block from the shared
  speed factor. This keeps the shared wow exact to the block while the inner
  loop stays a float add, wrap and table read.
- **Two hits on one track.** On the real instrument two openings on the same
  row at the same time are one wider opening: phase-coherent. With per-voice
  disc phases (v1, B5), overlapping hits of the same rows are phase-offset by
  their trigger distance and beat slightly. A per-track shared disc clock is a
  later extension (B9); it changes calibration, see B5.

#### B2.2 Unipolar light, film gamma, AC coupling

A density track transmits `T(phi) = 0.5 + 0.5 sin(2 pi phi)`; film gamma
bends it to `T^gamma`. The cycle table is built in `prepare` (off the audio
thread), once per published setup, from the live `an_gamma` base value:

```
raw[i]    = (0.5 + 0.5 * sin(2 pi i / N))^gamma          N = 2048
mean      = sum(raw) / N
table[i]  = (raw[i] - mean) / peak(raw - mean)           zero-mean, unit peak
dc        = mean / peak(raw - mean)                      DC per lit unit amplitude
```

Gamma 1 gives a pure sine and `dc = 0.5`; gamma 0.7 or 1.6 adds a second
harmonic around -30 dB and a smaller third. The table does not fit the
16-float `aux`; it lives in the voice-side half of the published setup (B4.3
proposes where). Because the shaped table carries harmonics, rows whose third
harmonic exceeds Nyquist must read a band-limited copy: `prepare` builds a
small mipmap, one table per octave (10 x 2048 floats = 80 KB), each with the
harmonics that fit; a pure sine (`an_gamma` = 1) needs no mipmap and the
voice skips it.

The voice sums, per sample, `sum_k a_k * table[...] + dc * sum_k a_k`. The
second term is the mean light; it moves whenever rows light or dim and the
AC-coupling high-pass (a `HighpassD` at `an_coupling` Hz, 5-40 Hz) turns each
move into the thump of the real channel amplifiers. `an_coupling` at its
minimum (5 Hz) makes the thump inaudible; the Swift reference renders the same
two terms, so fidelity holds.

#### B2.3 Slit aperture loss

A reading slit of width `w` scanning a track of spatial wavelength `lambda`
attenuates it by `|sinc(w / lambda)|`. Under the constant-wavelength inference
(A3.1) this is a uniform level; under the alternative (wavelength shrinking
with pitch) it is a treble roll-off. The engine exposes the second, since the
first is inaudible, as a per-row gain evaluated once when a partial starts:

```
g_k = |sin(pi x) / (pi x)|,   x = an_aperture * f_k / 20000
```

`an_aperture` = 0 is flat; 1 puts the first null at 20 kHz, about -3.9 dB at
10 kHz and -0.9 dB at 5 kHz. One `sin` and one divide per partial start is
negligible; the gain is structural (read at trigger), so the table of 720
values never needs to live in `aux`.

#### B2.4 Eccentricity wow and motor drift

A disc whose rotation axis sits `e` off the pattern centre at radius `r`
phase-modulates every track by about `(e / r) sin(2 pi R_d t)`, so the
instantaneous pitch deviation is `(e / r) cos(2 pi R_d t)`: a vibrato at the
disc's own rotation rate, 24 Hz on the top disc down to 0.094 Hz on the
bottom one. The model:

```
s_d(t) = 1 + wow_d * cos(2 pi R_d t + theta_d) + drift(t)
wow_d  = an_wow * 0.002 * u_d          u_d in [0.5, 1] from the bank seed
drift(t) = an_drift * 0.004 * (0.5 sin(2 pi 0.11 t + a) + 0.3 sin(2 pi 0.23 t + b) + 0.2 sin(2 pi 0.41 t + c))
```

`an_wow` = 1 is 0.2 % peak (3.5 cents) on the worst disc; `an_drift` = 1 is
0.4 % (7 cents) common to all discs, slow, aperiodic over a pattern. The
phases `theta_d`, `a`, `b`, `c` and the depths `u_d` come from the voice's
bank seed (`gdsp_bank_seed(track, k)`, streams via `streamRng`), so successive
hits wobble differently and a LOOP export equals playback pass for pass, like
every other seeded source. The drift is a sum of fixed sines, not a random
walk, so it is stateless, bit-exact between Swift and C++, and a function of
`t` alone. Both are computed once per block (speed factors), not per sample;
the block-constant increment is inaudible at 128-sample blocks (a 24 Hz
vibrato is sampled 14 times per cycle at 44.1 kHz / 128).

#### B2.5 Dust

Each disc carries a few specks at seeded angular positions on seeded rows.
When the disc phase crosses a speck's angle, the lit partial on that row (if
any) is dipped by a short raised-cosine notch:

```
specks per disc   = round(an_dust * 3)                    0...3
speck s           = (disc d_s, row r_s, angle alpha_s, width 0.004 rev, depth 0.9)
dip_k(t)          = 1 - depth * hann((phi_d - alpha_s) / width)  if row k == r_s
```

The check is a per-partial flag set at partial start (does a speck sit on my
row?) and a per-block test of whether any flagged partial's disc crosses its
angle this block, so the per-sample cost is zero unless a dip is in progress.
A dip on the top disc repeats every 41.7 ms (a 24 Hz buzz on that one pitch);
on the bottom disc every 10.7 s. `an_dust` = 0 removes every speck and is the
setting the click sweeps use.

#### B2.6 Mastic leakage floor

Rather than 720 quiet oscillators, the floor is pink noise from `Pink` fed by
`streamRng(seed, 2)`, scaled by `an_leak` and by the plate's mean brightness
(a dark plate leaks less), normalised by a `pinkPeak` computed in `prepare`
into `aux[0]`, exactly as the percussion engines normalise their pink
buffers. The approximation holds because 720 equal tones at 72 per octave
have equal power per octave. It is a noise param: the click sweeps set it to
0.

#### B2.7 The slit as envelope

The plate is stored as columns; the reader's position `p` (in columns)
advances `columnsPerSample = W / (L * stepSamples)` per sample for a plate of
`W` columns and `L` steps. At each column boundary the voice merges the new
column's sparse list into its partial set (rows that persist keep their
phase; new rows start at `frac(n_k * phi_d)`; rows that vanish get target 0
and are freed once they fall below -90 dB). Per sample each partial moves
toward its target through a one-pole:

```
a_k += (target_k - a_k) * c,     c = 1 - exp(-1 / (an_blur * columnSamples))
```

`an_blur` is the slit width in columns (0.05-4): at 0.05 a column edge is a
click, at 1 a note rises over one column, at 4 a smeared wash. It is a live
LFO target. With `an_blur` at its minimum, the reader can still never jump a
partial by more than one sample's worth of ramp, so no setting clicks harder
than the real instrument's slit.

Column time: a 4-step plate of 64 columns at 120 BPM (16th steps, 125 ms) has
7.8 ms columns; a 16-step plate of 1024 columns the same. The plate builder
chooses `W` so that a column is 4-16 ms at the plate's reference tempo; the
reader interpolates, so a slower tempo only lengthens the columns.

#### B2.8 The 20-channel readout

A static per-row gain from a 20-point curve (half-octave zones), exposed as a
single `an_tilt` macro (-1 dark ... +1 bright, a linear dB tilt across the 20
zones, +-12 dB at the ends). The half-octave bandpass filters themselves
reject only out-of-band light noise and are not modelled; the per-channel
dynamics units are out of scope.

### B3. Rendering strategy and CPU budget

Naive cost: 32 voices x 720 tracks x 48,000 samples = 1.1 x 10^9
partial-samples per second. Not possible. The design is sparse everywhere:

- **Sparse columns.** The plate builder stores, per column, the lit rows sorted
  by amplitude descending, capped at `an_partials` (8-128, default 64) with
  the quietest dropped. Dense plates (an STFT of a noisy sample) are thus
  pre-pruned at build time; the voice never sees more than the cap.
- **Per-voice partial set.** At most `an_partials` active partials, each a
  struct of {float phase, float inc, float amp, float target, float gain,
  uint16 row, uint8 flags} laid out as structure-of-arrays so the inner loop
  vectorises (NEON, four partials per lane group). Memory per voice at the
  128 cap: about 3 KB.
- **Inner loop cost.** Per partial-sample: phase add, wrap, table index,
  linear interpolation (two loads, one lerp), one-pole amplitude step,
  multiply-accumulate: 10-12 float ops. Scalar on Apple silicon about 1 ns;
  vectorised 0.3-0.5 ns. Estimates at 48 kHz:

| Load | Partial-samples / sample | Per sample | Share of one core |
|------|--------------------------|------------|-------------------|
| 1 voice x 64 partials | 64 | 25-65 ns | 0.1-0.3 % |
| 4 voices x 64 (one busy ANS track) | 256 | 0.1-0.25 us | 0.5-1.2 % |
| 8 voices x 128 | 1024 | 0.4-1 us | 2-5 % |
| 32 voices x 128 (worst case) | 4096 | 1.6-4 us | 8-20 % |

  The worst case is capped by a pool-wide partial budget (`kANSPoolPartials`,
  1024): when a new voice's column would exceed it, the pool trims the oldest
  voices' partial caps (dropping their quietest) rather than refusing the
  trigger. The release benchmark target (B7) is the 4 x 64 row.
- **Column merges.** Per column boundary, an O(cap) merge of two sorted row
  lists; at 8 ms columns this is 125 merges per second per voice, negligible.
- **Dense IFFT mode (later extension).** For plates with hundreds of lit rows
  per column, an inverse FFT per hop with phase advanced analytically per
  bin and Hann overlap-add renders any density at a fixed cost (a 4096-point
  real IFFT per 1024-sample hop is about 50 k flops per hop, under 1 % of a
  core per voice). The price is that 72-EDO pitches are not bin-centred, so
  each partial smears across neighbouring bins and the overlap-add softens
  attacks; it is a wash mode, not a replacement. It needs an allocation-free
  C++ FFT with twiddles and scratch allocated in `gdsp_create` (the layer
  rule puts it in GroovyDSP, not vDSP in Swift). Off by default; proposed as
  a discrete `an_render` menu once the oscillator mode has shipped.
- **Mipmapped tables.** When a user cycle replaces the sine (B4.1 c), the
  cycle has arbitrary harmonics and a row at 10 kHz would alias badly. The
  builder makes one band-limited copy per octave by FFT, keeping harmonics
  below Nyquist for the octave's top row, and the voice picks the copy by row
  at partial start. With the sine source and gamma 1 the voice reads the
  single table.

### B4. User material

Three levels, all producing the same asset: a plate of 720 rows x W columns
of 8-bit log-quantised amplitude (0 = dark, 255 = full; 0.25 dB per step
over 64 dB), plus the builder's per-column sparse lists and metadata.

#### B4.1 Levels

**(a) A score: PNG import or a painted plate.** An image is resampled to 720
rows (the image's bottom row is row 0; height is mapped linearly onto the 720
rows, so a 360 px image lights pairs of rows) and to `W` columns; brightness
(luma) is the amplitude. An image taller than 720 px is box-filtered down,
which is what a wide scratch does optically. A painted plate is the same
array edited in-app with a brush that scratches (adds) or smears (erases);
the painter is a separate UI item (B9). Virtual ANS and PhonoPaper images
(720 rows, 8 octaves from 65.4 Hz) import with a row offset of
`72 * log2(65.4 / 21.09)` = 117 rows so their pitches land on the same
frequencies.

**(b) A sound turned into a plate.** An STFT of a user sample mapped onto the
72-EDO grid:

- Three window sizes, chosen per row band to approximate constant Q: 16384
  samples for rows below 200 Hz (bin spacing 2.7 Hz at 44.1 kHz, still 6 rows
  per bin at 21 Hz: the bottom octave is inherently blurred), 4096 for
  200 Hz - 2 kHz, 1024 above. Hann windows, 75 % overlap, magnitude only.
- Row mapping: `row = 72 * log2(f / 21.09)`; each bin's energy is split
  between the two nearest rows by distance; rows gather energy from all bins
  inside +-1/144 octave of their centre.
- Columns: one per hop of the smallest window (256 samples, 5.8 ms), or
  coarser if the plate would exceed `W_max`.
- Magnitude quantised to the 8-bit log scale; a noise floor gate (-60 dB
  below the plate peak) darkens what the real plate could not scratch.
- What is lost: phase (so transients become onsets of sine clusters, which is
  the point of the exercise), everything between rows (a 440 Hz tone becomes
  rows 316 and 317 beating at 4 Hz), low-frequency time resolution (the
  16384 window smears bass onsets over 0.37 s), and anything above 21.6 kHz.
  The user hears the sample "through the ANS", which is the feature.
- Done in Swift with vDSP on the UI thread or a utility queue, never on the
  audio thread; the plate, not the audio, is what is kept.

**(c) A "disc": a single cycle from a user sample.** One period (64-2048
samples, pitch-detected or user-marked) is resampled to the 2048-sample
table, DC removed, peak-normalised, gamma applied, mipmapped per octave
(B3). All 720 tracks then play that cycle instead of a sine: a sawtooth disc
turns a thin scratch into a bright buzz and a cluster into a wall. This is
not something the real ANS could do (its discs were pure sines) and the
manual says so.

#### B4.2 Factory plates

The engine ships with a few built-in plates so it makes a sound before any
import: a single lit row (the test and calibration reference), a one-step
cluster drum (a 12-row band with a fast top and slow bottom edge), a
72-EDO glissando sweep, a four-step "Solaris" drone (slow wide bands with
beating), and a noise column. Factory plates are assets like any other,
embedded in the app, referenced by name, and are what the fidelity tests
render (B7).

#### B4.3 The asset path (generic, for ANS and future engines)

Polytope has no engine that reads user data today: a track setup is 32 slot
values, 8 discrete values, 21 gains and a 16-float `aux` per seed, all copied
by value in `gdsp_publish_track`, and everything the pool touches is
allocated in `gdsp_create`. The ANS needs a megabyte-scale immutable object
per track. Proposal:

- **A C++ asset type.** `GDSPAsset` (opaque), with `kind`
  (`GDSP_ASSET_PLATE`, later `GDSP_ASSET_CYCLE`, `GDSP_ASSET_SAMPLE`), a
  fixed-maximum layout (plate: 720 x `W_max` = 2048 columns of uint8,
  1.47 MB; per-column sparse lists capped at 128 entries of {uint16 row,
  uint8 amp}, 768 KB; tables and metadata), a 64-bit content hash, a
  generation number and an atomic reference count (`GDSPAtomic`, in the
  asset's own heap memory, never `&property`).
- **Built off the audio thread.** `gdsp_asset_create_plate(const uint8_t
  *rows720xW, int32_t W, const GDSPPlateMeta *meta)` decodes nothing itself:
  Swift decodes the PNG or runs the STFT, then hands the 8-bit array over;
  the C++ builder makes the sparse lists, the tables, the calibration gain
  (B5) and the hash. Allocation happens here, on the caller's thread
  (allocation is forbidden on the audio thread, not on the UI thread; the
  current "all storage at create" rule describes the pool, and assets are a
  new category with their own lifetime rule). The asset is immutable from
  this point.
- **Handoff.** The asset pointer rides in the track setup: a new
  `GDSPTrackSetup.asset` field (ABI bump), published by the existing
  `StreamedSetupPublisher` through `gdsp_publish_track` and adopted by the
  pool at the top of the next block like every other setup field. This is
  the TripleBuffer discipline (`Sequencer/TripleBuffer.swift`): one writer,
  the reader adopts only the newest publish at a boundary and never writes
  it, and each publish is full state. On the Swift side a `PlateAsset` class
  owns the handle; `PatternView` holds the per-track reference and republishes
  on every change through `batch`, so a compound edit publishes once.
- **Voices latch the pointer.** A voice takes the track's current asset at
  trigger (`VoiceInit` gains `const GDSPAsset *asset`), increments its
  reference count with `gdsp_atomic_exchange`-style arithmetic (a lock-free
  atomic add is nonblocking and allowed), and keeps that plate until it
  ends, when it decrements. A ringing voice is never retargeted to a new
  plate; the next hit plays the new one. A voice whose track switches engine
  mid-hit keeps rendering its old plate, as any voice of an old engine does
  under ruling J.
- **Retirement on the writer thread, respecting the protection window.**
  When Swift publishes a replacement, the old asset may still be (1) the
  pool's current setup pointer until the next block adopts the new one, and
  (2) referenced by ringing voices. The writer therefore frees an asset only
  when both hold: the pool's adoption generation (a `GDSPAtomic` the callback
  stores after adopting a setup, read by the writer) has passed the publish
  that replaced it, and its reference count reads 0 after that. Until then the
  old asset sits in a per-track retirement list on the UI thread (bounded:
  at most 8; beyond that the writer waits for the next poll tick, it never
  frees early). The 30 Hz poll (`pollAudioThread`) runs the retirement
  check. The audio thread never frees. `gdsp_reset` (quiescent) drops every
  voice reference, so the export snapshot and transport start can retire
  synchronously.
- **Export.** `OfflineRender` publishes the same asset to its own pool; the
  asset is shared by pointer (reference counted), not copied.
- **Preset embedding.** The `.groovy` JSON (`Models/GroovyPreset.swift`)
  stores the plate itself, not a file reference, so a preset is
  self-contained and the sandbox needs no security-scoped bookmarks: the
  720 x W uint8 array, PNG-encoded (lossless, 8-bit grey) and base64, with
  `W`, the length in steps, the source kind, the row offset and the content
  hash; a user cycle is stored as 2048 floats, also base64 (8 KB). Tracks
  sharing a plate store it once, keyed by hash. Size: a hand-scratched plate
  compresses to 5-30 KB; a dense STFT plate to 150-600 KB (base64 adds a
  third); a cap of 2 MB per plate and 8 MB per preset keeps load times under
  a second. `ParamMigration` treats the asset as engine-aware state (ANS
  only); a preset whose plate is missing or corrupt falls back to the "single
  row" factory plate and warns.
- **Generic by construction.** Nothing above is plate-specific except the
  builder; a future sampler or wavetable engine adds a `kind`, a builder and
  a voice that reads it, and reuses the handoff, latching, retirement and
  embedding.

### B5. Sequencer integration

- **Length in steps, from the step grid.** The plate's length `an_length`
  (1-64 steps, structural) is read at trigger together with the hit's step
  length in samples. `GDSPEvent` gains an `int32_t stepSamples` field for
  TRIGGER events (ENV events already carry it in `gain`), filled by pass 1
  from the sequencer's rounded whole-sample `stepSamples`, so a 4-step plate
  at any tempo ends exactly on the step boundary four steps later, and never
  drifts against the beat the way a BPM-derived clock would (the synced-LFO
  gotcha). Tempo changes affect the next hit, not a ringing one, like every
  other trigger-time value.
- **Hit length.** The voice lives `an_length x stepSamples + release`
  samples. `hitLength(const EngineInfo &, float sr)` currently returns `sr`
  or `sr / 2`; the ANS entry needs a per-engine override (`EngineInfo` gains
  `maxHitSeconds`, 30 s for the ANS; `VoiceInit.hitLength` is set from the
  trigger event and clamped to it). No per-sample storage depends on it, so
  the cap is a counter bound, not memory. `GDSP_MAX_TRACKS`,
  `GDSP_VOICE_SLOTS` and `GDSP_LIVE_VOICES` are unchanged; a long plate
  simply occupies its voice longer, and the pool's existing voice stealing
  applies.
- **Per-hit behaviour.** Each hit starts the reader at column 0 (or at the
  end for Reverse) and plays once; `an_loop` (Once / Loop / Ping-pong) keeps
  a drone going until the next hit on the track or a choke. A new hit on the
  same track starts a new voice; the previous one keeps reading its plate
  (no retrigger), so a 16th-note pattern on a 4-step plate layers four
  readers of the same plate at four offsets, which is the same thing as four
  staggered scratches on one real plate.
- **Tune transposes by rows.** `an_tune` is the engine table's `tuneSlot`
  (semitones, -12...12, knob shown in "st"). The pool converts it to Hz
  (`gdsp::tunedHz`) before the voice sees it, as for every tonal engine; the
  voice converts the tuned note to a row shift:
  `shift = round(72 * log2(tunedHz / kFallbackNoteHz))`, six rows per
  semitone, so C2 (the fallback note, 65.41 Hz) plays the plate as drawn,
  C3 shifts every row up 72, and a Tune LFO sweeps the shift in whole-row
  steps of 16.67 cents, latched per column (a ringing partial keeps its row;
  the next column reseats). Rows shifted below 0 or above 719 are dropped.
  The note table spans C1-B3 (32.7-246.9 Hz), a shift of -72 ... +116 rows.
  `sanitizeNoteHz` applies unchanged. This keeps `ParamMigration.bindingKey`
  engine-aware: the key is `an_tune`, unique to this engine.
- **Chokes.** A `GDSP_EVENT_CHOKE` fades the voice over the pool's standard
  fade; `an_release` (10 ms - 2 s) is the fade applied at the plate's end in
  Once mode and on a choke, through the same `CutFade`-style latched ramp so
  an unmodulated hit stays bit-exact with the reference.
- **Bank seeds.** The hit's seed (`gdsp_bank_seed(track, k)`,
  `k = counter++ % 4`, reset by `gdsp_reset` and `GDSP_EVENT_PASS`) feeds
  streams 0 (wow and drift phases and depths), 1 (dust specks) and 2 (leakage
  pink). Seed 0 of track 0 (`0x5EED`) is the one the Swift reference renders.
  Per-seed `seedScale` matching applies as for other engines; since the
  seeded sources are low-level (wow does not change RMS, leakage is quiet),
  the scales stay within a few hundredths of a dB.
- **Calibration at publish: normalise before saturation.** A dense plate is
  much louder than a single row (64 equal partials sum to +36 dB peak when
  in phase, about +21 dB RMS), so the fixed per-voice gain is essential and
  must come from the plate, not from the note. The builder computes, for the
  plate, the loudest 250 ms window (the column range of maximum summed
  amplitude), renders it once at the reference phase (disc phases 0 at
  window start, wow, drift, dust and leak at 0, gamma and aperture at the
  base values) and stores `1 / peak` as the plate's calibration gain; the
  setup's `gain[21]` copies it for every note (one calibration like
  percussion, since a row shift changes the aperture gains by well under
  1 dB). `gdsp_calibrate` renders a whole hit, which for a 30 s plate is far
  too slow for the 50 ms publish latency budget; the ANS entry therefore
  returns the asset's stored gain, and `gdsp_calibrate_stats` renders only
  the stored window. A new asset recalibrates on build; a knob change on
  `an_gamma`, `an_aperture`, `an_tilt` or `an_partials` republishes with the
  window re-rendered (a 250 ms render of at most 128 partials is about 1 ms).
  Because each hit starts its disc phases at 0 (v1), the measured peak is
  reproducible; if a per-track shared disc clock is added later (B9), the
  calibration window must be rendered at the worst of a few trial phases and
  the gain lowered by a 3 dB margin.
- **Velocity, pan, stems, mix ramps** are untouched (`velocityGain` at
  trigger, `GDSPMixRamp` per track). Polyrhythm / Phase stems B use the
  drifted params and `gainDrifted` as for every engine; TimbreDrift skips
  `an_tune` and the structural slots.
- **Trigger envelopes** (ENV 1-4) read their level buffers in sub-blocks of
  `GDSP_ENV_SUBBLOCK` like other voices, with the usual synth routes on the
  LFO-target slots below.

### B6. Proposed parameter table

Engine id `GDSP_ENGINE_ANS = 16` (append-only), `tonal = true`,
`tuneSlot = AN_TUNE`, `detuneSlot = -1`. Slot table `kANSSlots` in
`ANS.h`, keyed by the engine type's `name` ("ANS") in every Swift table.
Continuous slots are LFO targets unless marked structural (`target = false`)
or trigger-time (`atTrigger = true`), following `SlotInfo`.

**Parameters (16 continuous):**
| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| an_tune | -12 to +12 st | 0 | Tune in semitones around the step's note; 6 rows per semitone (Tune slot) |
| an_length | 1-64 steps | 4 | Plate length in steps, from the step grid (structural) |
| an_speed | 0.25-4 | 1.0 | Scan speed multiplier on the step-derived rate (live; 1 = plate ends on the step) |
| an_blur | 0.05-4 | 0.5 | Reading slit width in columns: attack and release of every note (live) |
| an_partials | 8-128 | 64 | Per-voice partial cap; the quietest rows of a column are dropped (structural) |
| an_gamma | 0.5-2 | 1.0 | Film gamma of the sine phonograms: harmonic colour of every track (prepare, trigger-time) |
| an_aperture | 0-1 | 0.2 | Slit aperture loss: sinc treble roll-off, first null at 20 kHz at 1 (trigger-time) |
| an_wow | 0-1 | 0.15 | Disc eccentricity: per-disc vibrato at each disc's rotation rate, 0.2 % peak at 1 (live) |
| an_drift | 0-1 | 0.1 | Motor drift common to all discs, 0.4 % peak at 1 (live) |
| an_dust | 0-1 | 0.0 | Dust specks on the discs: periodic dips on seeded rows (trigger-time; noise param) |
| an_leak | 0-1 | 0.03 | Mastic leakage: pink floor scaled by plate brightness (live; noise param) |
| an_coupling | 5-40 Hz | 15 | AC-coupling high-pass of the readout: how hard note starts thump (live) |
| an_tilt | -1 to +1 | 0 | 20-channel readout tilt, dark to bright, +-12 dB across the zones (live) |
| an_release | 0.01-2 s | 0.1 | Fade at the plate's end (Once) and on a choke (live) |
| an_drive | 0.5-11 | 1.5 | Output saturation (live) |
| an_hp | 20-400 Hz | 30 | Output high-pass cutoff (live) |

**Discrete (menus, `disc[]` in `discreteKeys` order, held per hit):**
| Parameter | Options | Default | Description |
|-----------|---------|---------|-------------|
| an_source | Sine disc / User cycle | Sine disc | What is printed on the tracks |
| an_direction | Forward / Reverse | Forward | Scan direction |
| an_loop | Once / Loop / Ping-pong | Once | What happens at the plate's end |
| an_plate | (asset reference, not a knob) | factory "Cluster" | The plate; chosen in the editor panel, embedded in the preset |

Knob curves: `an_blur` and `an_release` curve 2 (log-ish feel); the rest 1.
The randomiser rolls `an_tune` within -7 to +7 like other Tune slots, leaves
`an_length`, `an_partials` and the asset alone, and keeps `an_dust` and
`an_leak` under 0.3.

### B7. Testing and verification plan

In repo terms (`Tests/GroovyBoxTests/`, Swift Testing; conventions in
`docs/testing.md`):

- **Swift reference engine.** `ANSEngine: SynthEngine` renders the same model
  in Swift (`render(sampleCount:sampleRate:params:)`), reading its plate from
  the factory plate named by `params["an_plate_id"]` (the protocol's
  `[String: Double]` cannot carry an asset; factory plates are a registry
  keyed by a small integer, and the fidelity tests render those). It uses the
  shared `VoiceRng` streams, `highpassDouble`, the scalar table read and the
  same float operation order as the C++ voice, so the unmodulated seed-0x5EED
  hit matches within the suite's -60 dB RMS bound. `StreamedKitTests.
  everyEngineStreams` pins that the ANS is in `StreamedEngines.registry`.
- **Pitch.** A plate with one lit row `r` renders a tone whose FFT peak (zero
  padded, parabolic interpolation) lies within 2 cents of
  `round(225 * 2^((r mod 144) / 72)) * R_d`, with wow, drift, dust and leak
  at 0, for r in {0, 71, 143, 144, 359, 500, 719 clipped by Nyquist}; a
  second test asserts the integer-cycle table itself is within 4 cents of
  `21.09 * 2^(r / 72)` for every r. A Tune test renders C3 and C2 and asserts
  the C3 spectrum equals the C2 spectrum shifted 72 rows (peak-matched within
  0.1 dB).
- **Aperture.** Lit rows at 1, 2, 5, 10 and 15 kHz with `an_aperture` 0 and
  1: measured level differences equal `20 log10 |sinc(f / 20000)|` within
  0.1 dB.
- **Slit.** A one-row plate lit from column 8: with `an_blur` 1 the envelope
  reaches 63 % of its target one column time after the edge (within 5 %);
  with `an_blur` 0.05 within a tenth of a column.
- **Step grid.** At 90, 120 and 171 BPM, a 4-step Once plate's last non-zero
  sample (before release) sits within one sample of `4 x stepSamples` from
  the trigger; a second test changes the tempo mid-hit and checks the ringing
  voice ignores it. Pick lengths with a non-whole ratio to the master
  pattern (the polymeter gotcha) when the test touches track lengths.
- **Calibration.** The dense factory plate (all 720 rows lit, cap 128) and
  the single-row plate both render a pre-saturation peak of 1.0 +-0.5 dB after
  their gains; the 4-seed spread of post-saturation RMS is under 0.25 dB
  (the current worst engine is 0.228 dB).
- **Audio-thread safety.** `AudioThreadSafetyTests` gets ANS cases: zero
  malloc / free around `renderBlock` for the first block after a plate
  adoption, the block in which a voice starts, a block with a column merge at
  the 128 cap, a block with a dust dip, and a block in which an old asset is
  retired. `gdsp_malloc_counter_begin` / `_end` as today. A positive control
  retires an asset from the audio thread in a test-only mutant and must fail.
- **Asset lifetime.** Publish plate A, trigger a 4-step voice, publish plate B
  mid-hit: the voice finishes on A (its spectrum is A's), the next hit plays
  B, A's reference count hits 0 only after the voice ends, and A is freed only
  after the pool's adoption generation passed B's publish; a test with eight
  rapid republishes checks the retirement list bounds and that nothing leaks
  (counts of create and destroy match).
- **Click sweeps.** `StreamedSweep` / `StreamedSmoothing` over every live
  slot with `an_dust` and `an_leak` at 0 (the noise-floor gotcha), on the
  single-row and cluster plates; `gdsp_debug_set_smoothing(h, 0)` is the
  mutant that must go red. `an_tune` steps in whole rows by design: its sweep
  asserts step sizes of exactly one row and no sample discontinuity larger
  than the slit allows.
- **Preset round trip.** Encode a plate into `.groovy` JSON, decode, compare
  hashes; load a preset with a corrupt plate payload and assert the fallback
  plate and a warning; assert an 8 MB preset still loads under one second.
- **Manual.** `ManualCompletenessTests` requires the Part 1 page
  ("ANS: scratch a score and the machine plays it") and the Part 2 In depth
  section (`ManualAnchors.ansDepth`) and a context-help anchor per new
  control.
- **Benchmark.** `StreamingBenchmark` (`GROOVY_BENCH=1 swift test -c release
  ... --filter StreamingBenchmark`) gains an ANS scene: one ANS track, four
  overlapping 64-partial voices, at most 2 % of one core at 48 kHz with
  128-sample blocks on the benchmark machine, and the 8 x 128 scene at most
  6 %; the dense IFFT mode, when it exists, at most 1 % per voice.
- **Xcode sync.** New `.cpp` files need `xcodegen generate` and the committed
  project; `groovy-verify` checks it.

### B8. Open questions

1. **Per-voice or per-track disc clock?** v1 starts every hit's discs at
   phase 0 for exact fidelity and calibration; the real instrument has one
   clock for everything. Decide after listening to overlapping hits.
2. **Row 0 frequency.** 21.09 Hz (the inferred final-model table) or 65.4 Hz
   (Virtual ANS / PhonoPaper compatibility, which the import offset handles)?
   The table choice fixes which rows a given note shifts to.
3. **Constant spatial wavelength.** If true, aperture loss is flat and
   `an_aperture` is a fiction; the knob stays because it is useful, the
   manual says it is a what-if.
4. **Where the shaped table and mipmap live.** `aux` is 16 floats; the table
   needs 8-80 KB per published setup. Options: inside the asset (rebuild on
   gamma change, which makes gamma an asset-level param), or a second
   per-track voice-side block in the pool filled by `prepare` (an ABI change
   touching every engine's setup struct). Lean to the first.
5. **Hit length cap.** 30 s bounds a voice's life; 64 steps at 60 BPM 16ths
   is 16 s, at 40 BPM 24 s. Long enough? Loop mode makes it moot.
6. **Plate editor scope.** Brush, line, smear, zoom, row grid lines at every
   sixth row (the semitones), audition on hover: a UI item of its own, with
   `docs/UI_GUIDELINES.md` updated for the first canvas-style control.
7. **Audio-to-plate placement.** In the editor panel (a drop zone plus an
   analyse button) or in the Import menu? Analysis takes 50-300 ms for a
   4-second sample; it must not block the main thread.
8. **20-channel dynamics.** The real channels had expanders and a
   "liveliness" modulator; nothing is known about their settings. Skip until
   someone measures the instrument.
9. **Factory plate content.** Who draws them, and does one quote *Solaris*?
   Keep them abstract.

### B9. Phased plan

Each phase is one or more Loop queue items with a spec in `docs/plans/`
(`YYYY-MM-DD-ans-<phase>-design.md`), "Done when" conditions from B7, and a
manual update in the same item.

- **Phase 0: spike (no code in the app).** An offline Swift script renders a
  PNG plate through the B2 model to WAV, to settle the open questions 1-3 by
  ear and fix the default values. Output goes to `docs/plans/` as a spike
  note, not to `docs/engines/`.
- **Phase 1: the asset path.** `GDSPAsset`, `gdsp_asset_create_plate`,
  `GDSPTrackSetup.asset`, `VoiceInit.asset`, reference counting, adoption
  generation, retirement on the poll, `gdsp_reset` behaviour, preset
  embedding and migration, the ABI bump, and the lifetime and zero-allocation
  tests, exercised by a test-only consumer so it ships before any engine
  depends on it. `README.md` and `CLAUDE.md` (architecture section) gain the
  asset rules.
- **Phase 2: the engine core.** `ANS.h/.cpp` voice with the sine disc,
  integer cycle counts, sparse column reader, slit smoother, Tune by rows,
  step-grid length, `GDSPEvent.stepSamples`, `EngineInfo.maxHitSeconds`,
  per-plate calibration, the Swift reference, factory plates, the editor
  panel's plate picker, fidelity, pitch, slit, step-grid and calibration
  tests, the benchmark scene, manual Part 1 and Part 2, and the engine
  entries in `docs/engines/SYNTH_ENGINES.md`.
- **Phase 3: the imperfections.** Gamma table and mipmap, aperture, wow and
  drift, dust, leakage, AC-coupling thump, 20-channel tilt, with their tests
  and click sweeps, and the seed-scale matching.
- **Phase 4: user material.** PNG import with the PhonoPaper offset, the
  plate painter, audio-to-plate STFT, the user cycle source with its mipmap.
  Each is its own item; the painter is the largest.
- **Phase 5: extras.** Dense IFFT render mode, per-track shared disc clock,
  Loop / Ping-pong refinements (loop crossfade of the slit), a plate-position
  LFO target (scrubbing), and `an_speed` negative range for live reverse.

---

## Sources

- [ANS synthesizer -- Wikipedia](https://en.wikipedia.org/wiki/ANS_synthesizer)
- [Yevgeny Murzin -- Wikipedia](https://en.wikipedia.org/wiki/Yevgeny_Murzin)
- [ANS (album) -- Wikipedia](https://en.wikipedia.org/wiki/ANS_(album))
- [72 equal temperament -- Wikipedia](https://en.wikipedia.org/wiki/72_equal_temperament)
- [Oramics -- Wikipedia](https://en.wikipedia.org/wiki/Oramics)
- [The 'ANS Synthesiser' Yevgeny Murzin, Russia, 1958 -- 120 Years of Electronic Music](https://120years.net/the-ans-synthesisereugeniy-murzinsoviet-union1958-2/)
- [ANS synthesizer -- Monoskop](https://monoskop.org/ANS_synthesizer)
- [Anton Rovner, "The Music of Alexander Nemtin and Stanislav Kreichi for the ANS Synthesizer", Problemy muzykal'noi nauki / Music Scholarship 2015, 1 (18), pp. 38-42](https://journalpmn.ru/index.php/PMN/article/download/17/12)
- [Yu. Dmitryukova et al., article on the ANS (Russian, PDF) -- muzelectron.ru](https://muzelectron.ru/pdf/dmitriukova_ans_1.pdf)
- [Anna Kolosova, "How the unique Soviet ANS synthesizer was created and what happened to it" (Russian, after Gleb Anfilov's "Physics and Music") -- Habr, 30 October 2025](https://habr.com/ru/articles/961642)
- [Mir Hi-Fi, "Turning an image into music: a web synthesizer with visualisation" (Russian; mentions the ANS and PIXELSYNTH) -- Habr, 26 March 2022](https://habr.com/en/articles/656389)
- [Snob, "Cosmic music: who invented the synthesizer" (Russian), 26 September 2023](https://snob.ru/history/kosmicheskaya-muzyka-kto-pridumal-sintezator/)
- [Synth-Aesthesia: Soviet Synths and the ANS -- Red Bull Music Academy Daily, 2012](https://daily.redbullmusicacademy.com/2012/08/history-soviet-synth-ans)
- [Soviet synthesizer bridged occultism and electronic music -- Boing Boing, 2012](https://boingboing.net/2012/06/27/synth.html)
- [The ANS Synthesizer -- Synthtopia](https://synthtopia.com/?p=13441)
- [Rare Russian ANS Synthesizer Demonstrated -- Synthtopia, October 2009](https://www.synthtopia.com/?p=17854)
- [ANS: amazing, eerie Russian optical synth, now iOS -- CDM, 2013](https://cdm.link/2013/10/ans-amazing-eerie-russian-optical-synth-now-ios-links-links-vids/)
- [ANS photoelectric synth: the revolution in sound manipulation -- Age of Audio](https://ageofaudio.com/en/photoelectric-synth-ans-the-revolution-in-sound-manipulation/)
- [Der erste sowjetische Synthesizer fasziniert bis heute -- SRF, 19 February 2014](https://www.srf.ch/kultur/musik/musik-der-erste-sowjetische-synthesizer-fasziniert-bis-heute)
- [Music Reissues Weekly: Musical Offering -- The Arts Desk](https://theartsdesk.com/new-music/music-reissues-weekly-musical-offering-works-soviet-era-ans-synthesiser)
- [A Unified Art of Sound and Light (Musical Offering, Cold Spring reissue) -- The Sound Projector, November 2024](https://www.thesoundprojector.com/2024/11/09/a-unified-art-of-sound-and-light/)
- [Eduard Artemyev's Compositional Strategies -- East European Film Bulletin](https://eefb.org/retrospectives/eduard-artemyevs-compositional-strategies/)
- [Coil, COILANS -- Brainwashed discography](https://www.brainwashed.com/common/htdocs/discog/coilans.php)
- [Moscow's electroacoustic wizard has died, at 85 (Stanislav Kreichi) -- Slipped Disc, May 2021](https://slippedisc.com/?p=691765)
- [Andrey Smirnov, Graphical sound in the USSR -- asmir.info](https://asmir.info/gsound1.htm)
- [Painting sound and music, part 2 (Variophone, Yankovsky; cites Smirnov, "Sound in Z", 2013) -- Song of the Atom](https://songoftheatom.substack.com/p/painting-sound-and-music-2)
- [RCA Photophone, "Projector Sound Heads" (1932 course notes, PDF) -- worldradiohistory.com](https://www.worldradiohistory.com/Archive-Courses/RCA-1932/RCA-58-03-Projector-Sound-Heads.pdf)
- [Forgotten technologies: the Optigan -- RedShark News](https://www.redsharknews.com/audio/item/4130-forgotten-technologies-the-optigan)
- [Virtual ANS User Manual -- WarmPlace](https://www.warmplace.ru/soft/ans/manual.php)
- [WarmPlace Virtual ANS review -- Sound on Sound, December 2013](https://www.soundonsound.com/reviews/warmplace-virtual-ans)
- [U&I Software MetaSynth XX / CTX review -- Sound on Sound, February 2023](https://www.soundonsound.com/reviews/ui-software-metasynth-xx-ctx)
- [Warren Burt, "Drawn Out Sounds" (Coagula) -- eContact! 3.2, October 2000](https://econtact.ca/3_2/DrawnOutSounds.htm)
- [Meet the programmers: Photosounder -- MusicRadar, October 2013](https://www.musicradar.com/news/tech/meet-the-programmers-photosounder-586600)

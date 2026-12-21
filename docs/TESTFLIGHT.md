# TestFlight runbook

How to ship a GroovyBox beta to TestFlight once your **Apple Developer Program
enrollment is active**. The packaging scaffolding is already done -- this file is
the human checklist for the account/upload/tester steps that need a real Apple
team and cannot be automated here.

## Facts you'll reuse

| Field | Value |
|-------|-------|
| Bundle identifier | `com.tonefreak.groovybox` |
| Team ID | `AM3K2TRA8U` (Apple Developer Program, individual) |
| App Store listing name | `Polytope: Drum Machine` ("GroovyBox" was taken) |
| App display name | `Polytope` (`PRODUCT_NAME`); bundle on disk is `Polytope.app` |
| Marketing version | `0.9.0` (`MARKETING_VERSION` in `project.yml`) |
| Build number | `4` (`CURRENT_PROJECT_VERSION` in `project.yml`) -- next upload. Spent: 1 (2026-09-20), 2 (2026-09-28); 3 was never uploaded (its notes went into 0.9.0 (4)) |
| App category | Music (`public.app-category.music`) |
| Platform | macOS, deployment target 14.0 |
| Entitlements | App Sandbox, user-selected file read-write, app-scoped bookmarks, Music folder read-write (`GroovyBox.entitlements`, written by xcodegen from `project.yml` `entitlements.properties`) |
| Project | `GroovyBox.xcodeproj` (generated from `project.yml` via xcodegen) |

The app is **output-only audio** (no microphone). It reads and writes files
through the user-driven save/open panels, keeps chosen folders (the default
export folder, the Recordings folder) as app-scoped security bookmarks, and
saves live recording takes to `~/Music/Polytope/Recordings` without a prompt
(the Music-folder entitlement), so the sandbox needs nothing beyond those
four entitlements. Edit them in `project.yml`, never in
`GroovyBox.entitlements` directly (xcodegen rewrites it). Do not add network/mic/JIT entitlements unless a future
feature actually requires them -- each one you add is one more thing the
sandbox can deny at runtime for testers.

## (a) Development Team -- DONE

Signing is **Automatic** and `DEVELOPMENT_TEAM` is set to `AM3K2TRA8U` in both
the top-level `settings.base` and the target's `settings.base` of `project.yml`,
with `GroovyBox.xcodeproj` regenerated from it. Hardened Runtime is `YES`
(required for notarization/distribution). Nothing to do here.

If the team ever changes, edit both `DEVELOPMENT_TEAM` entries in `project.yml`,
run `xcodegen generate`, and commit both the yml and the project. Do not set it
only in the Xcode UI -- that edit lands in the generated project and is lost on
the next `xcodegen generate`.

You do **not** need to create a signing certificate by hand. With Automatic
signing, Xcode creates the managed distribution cert and provisioning profile on
the first Archive, provided the Apple ID is signed in under Xcode -> Settings ->
Apple Accounts.

## (b) Create the App Store Connect app record

1. Sign in to <https://appstoreconnect.apple.com> -> **Apps** -> **+** -> **New App**.
2. **Platform:** macOS.
3. **Name:** **`Polytope: Drum Machine`** (22 of the 30 characters allowed).
   **GroovyBox is taken** on the App Store, which is why the listing needed its
   own name. As of build 2 the app itself is also named Polytope (`PRODUCT_NAME`
   in `project.yml`, so `CFBundleName`, the menu bar, Finder and the Dock all
   agree). The **bundle identifier stays `com.tonefreak.groovybox`** and so does
   the repo -- changing the identifier would mean a new App Store record and
   would throw away the approved build.
   If `Polytope` is somehow taken too, fall back to **`Ergodic: Drum Machine`**.
4. **Bundle ID:** select `com.tonefreak.groovybox`. If it's not in the list,
   register it first at **Certificates, Identifiers & Profiles -> Identifiers ->
   +** (App ID, macOS, explicit bundle ID `com.tonefreak.groovybox`), then come
   back.
5. **SKU:** any internal string, e.g. `groovybox-macos-001` (never shown to users).
6. **User Access:** Full Access is fine.

### Why "Polytope"

Xenakis's term (*poly* + *topos*, "many places") for works that fused
algorithmically generated sound with structure in space. It is an umbrella by
construction, which is the point: 15 synthesis engines and 8 rhythm generators,
each a different place in one machine. The lineage is earned rather than
decorative -- `StochasticEngine` is Xenakis's, and the sieve theory in
`docs/plans/2026-11-07-tuning-systems-design.md` is his too. Nothing in audio software uses the name.

Names considered and rejected, with reasons, so nobody re-treads this:

| Name | Why not |
|------|---------|
| Vosim | Best heritage story (Kaegi + Tempelaars, Institute of Sonology Utrecht, 1973-78) but occupied: VOSIMSynth on KVR, and Puremagnetik's Speektra sells on the method |
| Stochos / Stochas | Doubly taken -- Bokesoy & Pape's stochastic synthesis software, and Surge Synth Team's step sequencer plugin |
| Manifold | Taken twice -- Strange Audio DSP's maniFold and Orchestral Tools' Manifold |
| Obscura | Taken -- Occult Audio, 2025 |
| Wunderkammer | Taken -- Wunderkammer WoO.1 sampler |
| Microsound | Clean, but Roads' term covers only the granular/pulsar half; says nothing about waveguide, modal or Karplus-Strong |
| Aksak | Clean and apt for the rhythm generators, but names one generator rather than the whole machine |

**Parked: `Quindar`** -- the 2,525 / 2,475 Hz sine beeps that keyed NASA's
remote transmitters through Mercury and Apollo. Already in the app as a hidden
engine: `QuindarTone` is not in `SynthEngines.all`, it is the CAPCOM easter egg
(`PatternView.swift`, activated by naming a track CAPCOM). Zero collisions
anywhere in audio. Held back for a future
product or the v1.x Audio Unit. Note the dormant 1962 Quindar Electronics
trademark covers telemetry instrumentation, a different class -- check before
committing to it commercially.

### What you do NOT need to fill in yet

Creating the record drops you on the **Distribution** tab, showing "macOS App
Version 1.0" with screenshots, description, keywords and promotional text. That
is the public App Store listing. **Internal TestFlight needs none of it.** Leave
it blank and do not press **Add for Review** -- that submits for App Store
review, which is not a beta.

Leave the version record at **1.0** even though the build is `0.9.0`. TestFlight
lists builds by their own version string, so the mismatch is harmless, and 1.0
is the right placeholder anyway: the roadmap put TestFlight at v0.9 and App Store
distribution at v1.0 (issue #17).

App Privacy and the listing metadata become mandatory only at App Store
submission (v1.0), not for internal testing.

## (c) Archive in Xcode

0. **Release notes first.** Claude drafts the new build's `ReleaseNotes.all` entry (`Sources/GroovyBox/Models/ReleaseNotes.swift`) from the commits merged since the last upload and the issues they closed, and the user edits it. Then bump `CURRENT_PROJECT_VERSION` in `project.yml`, `xcodegen generate`, `swift test` (`ReleaseNotesTests` fails if the entry or the regeneration is missing), and commit. For 0.9.0 (4) the entry and the bump are done; the user approved the text on 2026-11-06. 0.9.0 is a new marketing version, so its first build goes through Beta App Review again (see "Review is per version"). The entry's text can be reused for the "What to Test" field.

1. `open GroovyBox.xcodeproj` -- **not** `Package.swift`. See the trap below.
2. Set the active scheme to **GroovyBox** and the run destination to
   **My Mac** (Release/"Any Mac" -- Archive always builds Release).
3. **Product -> Archive.** Wait for the build; the Organizer opens on success.
   - If Archive is greyed out, make sure the destination is a real Mac (not a
     simulator/"Any Mac (Designed for iPad)").
4. **Check the archive's type in the Organizer before distributing.** It must say
   **macOS App Archive**. If it says **Generic Xcode Archive**, you archived the
   SwiftPM executable -- see below.
5. **Sandbox smoke check on the archived build** (the unsandboxed `swift test`
   cannot cover these): save a preset with PRESETS > Save as Preset, then
   delete it from the PRESETS menu and check it lands in the Trash
   (`PresetLibrary.delete` uses `FileManager.trashItem`; a failure shows
   "Could not delete the preset" and keeps the file).

### Trap: two things in this repo are called "GroovyBox"

The SwiftPM package and the Xcode app target compile the same sources and both
produce a product named GroovyBox, so **both expose a scheme called "GroovyBox"**
and the Organizer shows the same name for either. The only thing that
distinguishes them is which file you opened in Xcode.

Archiving the SwiftPM executable succeeds, silently, and gives you a useless
archive: **Distribute App then offers only "Custom"**, with no App Store Connect
option. Diagnose it from the archive itself:

```bash
ARCH=$(ls -td ~/Library/Developer/Xcode/Archives/*/*.xcarchive | head -1)
plutil -p "$ARCH/Info.plist" | head -20
find "$ARCH/Products" -maxdepth 2
```

| | Good (app target) | Bad (SwiftPM executable) |
|---|---|---|
| Info.plist | has an `ApplicationProperties` dict | has no `ApplicationProperties` |
| Products | `Products/Applications/GroovyBox.app` | `Products/usr/local/bin/GroovyBox` |
| Organizer | macOS App Archive | Generic Xcode Archive |

Fix: quit Xcode, `open GroovyBox.xcodeproj`, archive again, and delete the bad
archive from the Organizer so it can't be uploaded by mistake.

## (d) Upload to App Store Connect

1. In **Organizer** (Window -> Organizer if it didn't open), select the new
   archive -> **Distribute App**.
2. Choose **App Store Connect** -> **Upload** -> **Next** through the defaults
   (let Xcode manage signing; keep symbols on for crash reports) -> **Upload**.
3. After upload, the build appears in App Store Connect under
   **TestFlight -> Builds** within a few minutes; it shows "Processing" first.
   You may get an email asking to confirm export-compliance / encryption -- this
   app uses no custom encryption, so answer **No** to the encryption question
   (or set `ITSAppUsesNonExemptEncryption = false` in the Info.plist to skip the
   prompt on future uploads).

### Tag every upload

After a successful upload, tag the commit you archived with its version and push the tag:

```bash
git tag -a v0.9.1 <archived-commit> -m "Polytope 0.9.1 (5), uploaded to TestFlight"
git push origin v0.9.1
```

One tag per uploaded marketing version (v0.9.0, v0.9.1, ...), on the exact commit that was archived, so every TestFlight build can be traced back to its source. Claude does this as part of every release.

## (e) Internal testing (no Beta App Review)

1. App Store Connect -> your app -> **TestFlight** tab.
2. Under **Internal Testing**, **+** to create a group (e.g. "Core testers").
3. Add testers by their **Apple ID email**. They must each be added as users in
   **Users and Access** first (role: at least Developer/Marketing or Customer
   Support with the app assigned) -- internal testers are limited to people on
   your team (up to 100).
4. Assign the processed build to the group. Internal testing needs **no Beta App
   Review**, so testers get the invite as soon as processing finishes.
5. Testers install the **TestFlight** app from the Mac App Store, accept the
   email invite, and install GroovyBox from there.

(External testing -- up to 10,000 testers via public link -- requires a one-time
**Beta App Review** per version. Not needed for the first internal round.)

## (f) External testing

Use this for testers who should NOT have App Store Connect access -- which is
most of them. Internal testers must each hold a role (Account Holder, Admin, App
Manager, Developer or Marketing) on the account, so they can see your account
content. External testers need none of that.

Cost: a beta app description, a feedback email, and **Beta App Review** on the
first build of each version. How long it takes varies: 0.9.0 (4) was approved
within a few hours (2026-11-06), while guides from 2026 report up to 2-7 days.
Submit it the same day you upload, and run internal testing in parallel rather
than waiting.

1. TestFlight tab -> **External Testing** -> **+** -> name the group.
2. Add testers by email, or enable the **public link**.
   - The invite address can be **any email** -- it does not have to be an Apple
     Account. Testers redeem on a Mac signed into whatever Apple Account they
     normally use, which may be a different address entirely. (Internal testers
     are the opposite: those must be Apple Accounts, since each is an App Store
     Connect user.)
   - No email on the test machine? Opening the invite link in a browser shows a
     **redemption code** to type into TestFlight instead.
   - Tell testers to pick one Apple Account and stay on it -- a tester links to
     a single account, and redeeming across two accounts causes trouble.
   - This is a macOS app, so testers need **TestFlight for Mac** (Mac App Store,
     macOS 12+). Many people only know TestFlight from iPhone.
3. Assign the build; App Store Connect then asks for **Test Information**.
4. Fill in the copy below, add the contact details it asks for (name, email,
   phone), and submit for review.

### Beta App Description (paste-ready)

Updated for 0.9 (2026-11-23).

```
Polytope is a drum machine and synthesizer for macOS. Every sound is
synthesized live -- there are no samples or loops anywhere in the app.

Six tracks, each able to run any of 14 synthesis engines, from analog-style
drums and Karplus-Strong strings to FM, waveguides, VOSIM, pulsar, stochastic
and scanned synthesis. Patterns are drawn by hand or generated by rhythm
algorithms such as Euclidean, Aksak, polyrhythm, phase and Golomb rulers.

Each track has its own length, velocity, filter, crusher, stutter, delays and
reverbs; LFOs and envelopes can move almost any knob. The master bus adds
compression, tape, transformer and valve colour and a limiter. Record live
jams, export WAV, AIFF or MIDI, and save presets.

Feedback wanted on sound quality, CPU load, and anything that crashes or
misbehaves.
```

### What to Test -- build 0.8.0 (1)

```
First TestFlight build. This is the first time the app has run sandboxed and
signed rather than as a developer build, so the priority is whether anything the
sandbox touches still works:

- Saving and loading .groovy preset files
- Exporting WAV, AIFF and MIDI, including per-stem export
- Audio output: any crackles, dropouts, or silence

Beyond that, play with the rhythm generators and the synthesis engines and tell
me what sounds wrong, what sounds good, and how it behaves on your machine.

Known gaps in 0.8: the modulation system is partial (LFOs route to filter and
crusher parameters; envelope followers are not built yet).
```

### What to Test -- build 0.8.0 (2)

Uploaded 2026-09-28, distributed to both groups the same day (no fresh review
needed: 0.8.0 was already approved).

```
New in 0.8.0 (2):

- New name and icon. The app is now called Polytope: the menu bar, Dock
  and window title should all say Polytope, with the new icon.
- Fibonacci rhythm: pick any range of the Fibonacci sequence with BEGIN
  and END. Typed values snap to the nearest Fibonacci number; the arrows
  jump between them. The new WRAP switch folds numbers past the pattern
  length back onto the grid (17 on a 16-step pattern lands on step 1).
  The readout shows the resulting steps and which numbers were dropped
  or wrapped.
- Timbre drift (Phase and Polyrhythm): the new TIMBRE DRIFT knob makes the
  second stem sound slightly different from the first instead of an
  exact copy.
- Export: panned tracks now keep their pan in WAV/AIFF exports. They were
  exported centred before.
- Your preference defaults and "restore last session" now actually apply
  at launch. In build 1 they were silently ignored.
- The engine menu stays open while the sequencer is playing.

Please check:
- Quit with Cmd+Q and reopen: does your last pattern come back (with
  "restore last session" set in Preferences)?
- Export a pattern with a track panned left or right: does the file
  match what you hear?
- Fibonacci with large ranges, WRAP on and off.
```

### What to Test -- build 0.9.0 (4)

Uploaded 2026-11-06; Beta App Review took a few hours.

```
Big update. The headline change: every sound engine has been rewritten in C++
and now runs live. Please play your favourite sounds and tell me if anything
sounds different or wrong.

New to try: the rebuilt PITCH delay (push FDBK above 1), trigger envelopes
(LFO Routing window, Cmd+Shift+L), live recording (Cmd+R), the Presets menu,
velocity editing, per-track lengths, and the manual (Help > Polytope Manual).

Please report crashes, audio dropouts, clicks, and anything that behaves
oddly. Help > What's New in Polytope lists everything.
```

### What to Test -- build 0.9.2 (6)

Uploaded 2026-11-23. (0.9.1 (5), 2026-11-07: modulation on/off clarity; its
text is not recorded here.)

```
Polytope 0.9.2 -- a fix release for 0.9.

Fixed: a freeze when typing a tempo. Tapping TAP and then clicking the BPM
number could hang the app (spinning beachball) while the audio kept playing.
Please try exactly that: tap TAP a few times, then click the BPM number, type
a tempo and press Return. Also try Escape, Tab and clicking elsewhere to close
the field. If it still freezes, please tell me which macOS version you run.

New in 0.9.1 and 0.9.2: LFOs and envelopes now show clearly when they are
switched off, and your first binding switches them on. Help > What's New now
lists every 0.9 build, so you can see everything that changed in 0.9.

What to listen and look for in 0.9 overall:
- Every sound engine was rewritten and now runs live. Play your favourite
  sounds and tell me if anything sounds different or wrong.
- The rebuilt PITCH delay (push FDBK above 1), the trigger envelopes
  (LFO Routing window, Cmd+Shift+L), live recording (Cmd+R) and presets.
- Crashes, freezes, audio dropouts or clicks: tell me what you did just
  before, and your macOS version.

Send feedback through TestFlight (screenshot or crash prompt) or message me
directly.
```

### What to Test -- build 0.9.2 (7)

Drafted 2026-11-25; same marketing version, but it still went to Beta App Review (see "Review is per version").

```
Build 7 is a small fix release, with no new features.
- The LFO sample-and-hold shape runs more steadily while audio plays. It still
  gives new levels on each play, and an export from bar 1 now plays the same
  levels you heard.
- Fixed a rare overshoot of the SVF 12 filter at full resonance with DRIVE.
- The PITCH delay uses a little less CPU at its busiest moments, with the same
  sound.

Please check: an LFO set to sample-and-hold on a filter, played and then
exported.
```

### What to Test -- build 0.9.2 (8)

Drafted 2026-11-25; same marketing version; may still get a short Beta App Review (see "Review is per version").

```
Build 8 adds three small things you asked for.
- About Polytope (in the Polytope menu) shows the version and build, whether
  it is a beta, the release date, credits and acknowledgements, with links to
  the manual and What's New.
- MONO on the TRACK tab: when it is on, a new hit on the track cuts off the
  track's previous hit, with the same short fade as a choke. Off, hits
  overlap as before. It is saved with the pattern and works in exports.
- Undo and Redo now reach the pattern while the track name popover is open,
  as long as you are not typing in its name field. While you type, they
  still undo the typing.

Please check: MONO on a long bass or open hat, played and exported; Cmd+Z
while the track name popover is open, after clicking a colour; Polytope >
About Polytope and its Acknowledgements.
```

### What to Test -- build 0.9.2 (10)

Drafted 2026-12-12; same marketing version.

```
Build 10 moves every effect into Polytope's real-time audio core: CRUSH,
STUTTER, the delays, the reverbs and the master bus. They should sound
exactly as before; please tell me if anything sounds different, and report
any dropouts or clicks.
Also new: turning a delay or reverb length knob while a pattern plays
(Per-Band BASE / SPREAD, Waveguide FREQ, reverb SIZE, Spring TENSION,
PREDELAY) bends the sound briefly like tape instead of crackling.
```

### Feedback email

Not recorded here -- set it to whichever address you want testers writing to.
It is shown to every external tester, so consider whether you want your personal
Apple ID address on it.


### While the first build is in review

Adding testers is not gated by review; installing is.

- You CAN add external testers to the group while the build is under review.
- They CANNOT install until it is approved -- invitations go out on approval.
- Internal testers are unaffected and keep testing throughout.

### Gotcha: testers added during review never get invited

You can add external testers while a build is in Beta App Review, but **no
invitation is sent** -- at that moment there is no available build to invite them
to. Approval does **not** retroactively send those pending invites. The symptom:

- Group header says "2 Testers - 1 Build"
- Builds tab shows the build as **Testing** (so the build is fine)
- Testers tab shows every tester as **No Builds Available**, not "Invited"

Fix: select the testers and **Resend Invitation**, or remove and re-add them.
Either way the status flips to **Invited** and the mail goes out. Hit and fixed
2026-09-25 on the first external round.

Avoid it next time by adding testers *after* approval, or just use the
**Public Link**, which bypasses the invitation mechanism entirely -- worth
preferring when testers are on Gmail / Hotmail, where TestFlight invites are
routinely filed as spam.

### Review is per version, not per build

Beta App Review is required for the **first build of each marketing version**.
Later builds of the same version *may* skip full review; Apple decides per
build. Observed 2026-11-25: 0.9.2 (7) went to "Waiting for Review" for the
external groups although only the build number changed, and cleared the same
day. Expect a short review anyway; it is much faster than a first build.
Internal testers (section (e)) never wait for review, so add yourselves there to
get a build at once. Changing `MARKETING_VERSION` restarts the clock: the first
build of the new version is reviewed again (a few hours for 0.9.0, up to days at
busy times).

**So during a beta cycle, bump only `CURRENT_PROJECT_VERSION` and leave
`MARKETING_VERSION` alone.** Project rule since 2026-11-23: every new build raises only the build number (0.9.2 (7), (8), ...) until the user explicitly asks for a new version; tag such builds `v0.9.2-7`. 0.8.0 (2), 0.8.0 (3) and so on all reach testers
fast. Move to 0.9.0 when there is a real reason to, not per upload, and expect
to re-enter the review queue when you do.

## Crash reports

Polytope ships no third-party crash SDK: Apple's own reports are enough, as
long as every archive keeps its symbols. `project.yml` sets
`DEBUG_INFORMATION_FORMAT: dwarf-with-dsym` for Release, so each archive
holds a dSYM.

**Where crashes show up:**
- **Xcode Organizer > Crashes** (TestFlight builds): pick the Polytope app,
  then the build. Xcode downloads the reports App Store Connect collected
  from testers' Macs and shows them symbolicated, grouped by crash point.
- **App Store Connect > TestFlight > Crashes** (also listed under
  TestFlight feedback): crashes a tester sent with feedback, with their
  comment and the crash report to download.
- **A crash on your own Mac** (or a report a tester sends you directly):
  macOS writes it as an `.ips` file in `~/Library/Logs/DiagnosticReports`.
  Open it in Console (Crash Reports) or double-click it to open it in
  Xcode, which symbolicates it when the matching dSYM is on the Mac.

**Check that a build's dSYM was uploaded:**
- Organizer > Archives > the archive > right-click > Show in Finder >
  right-click the `.xcarchive` > Show Package Contents: `dSYMs/Polytope.app.dSYM`
  must exist.
- In Distribute App, leave **"Upload your app's symbols to receive
  symbolicated reports from Apple"** switched on.
- The dSYM matches a crash when its UUID equals the UUID in the report's
  Binary Images entry for Polytope:

  ```bash
  dwarfdump --uuid Polytope.app.dSYM
  ```

**Symbolicate by hand** (a report Xcode did not symbolicate): take the
architecture from the report (its Code Type / `cpuType`: `ARM-64` is
`arm64`, `X86-64` is `x86_64`, for an Intel Mac or Rosetta), Polytope's load
address from its Binary Images entry and the addresses from the crashed
thread's frames, then

```bash
atos -arch <arm64 or x86_64> -o Polytope.app.dSYM/Contents/Resources/DWARF/Polytope -l <load address> <addresses>
```

## Each subsequent upload: bump the build number

App Store Connect rejects a re-upload with a build number it has already seen.
Before every new Archive:

- Bump **`CURRENT_PROJECT_VERSION`** in `project.yml` (`1` -> `2` -> ...),
  run `xcodegen generate`, commit. (Bump `MARKETING_VERSION` too when the
  user-visible version changes, e.g. `0.8.0` -> `0.8.1`.)
- Add the new build's `ReleaseNotes.all` entry first and run `swift test`
  before Archive (see section (c) step 0).

The build number must strictly increase within a given marketing version; the
marketing version is what testers see, the build number disambiguates uploads.

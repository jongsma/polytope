extension ManualPage {
    static let presetsSessions = ManualPage(id: "presets-sessions", part: .using, title: "Presets and sessions", markdown: #"""
    # Presets and sessions

    Polytope keeps your work in two ways. A **pattern preset** holds the whole pattern; you keep presets inside Polytope with the PRESETS menu, or as .groovy files with Save and Open. The **session** is saved for you when you quit, so you can carry on where you left off.

    ## The PRESETS menu

    The **PRESETS** menu in the toolbar, after Save, loads a whole pattern in one click, with no file dialog. Its label shows the name of the loaded pattern, the same name as the window title, or PRESETS when the pattern has no name.

    - **Factory** starts with **Init**, which is the same clean slate as File > New Pattern, followed by a few starter patterns made with Polytope's own rhythm generators and default kit. Their names start with "Starter:". Factory presets cannot be changed or deleted.
    - **User** lists the presets you saved with Save as Preset, in alphabetical order, each with its artist after the name.

    Choosing a preset replaces everything in the current pattern. If the pattern changed since it was loaded or saved, Polytope asks first ("Load ...?"); **Cancel** is the default, so Return and Escape keep your work. A pattern you have not changed is replaced without asking. After Polytope reopens your last pattern at launch, the first preset you load asks once, so you can save that pattern first. Loading a preset keeps playing, so you can audition presets in time; Init stops playback, as New Pattern does.

    ## Save as Preset

    Choose **Save as Preset...** in the PRESETS menu or in the File menu, or press **Option+Cmd+S**. Type a **Name** and, if you like, an **Artist**; then click **Save** or press Return. The name and the artist are what the PRESETS menu shows. The name field starts with the pattern's current name, and the Artist field with the pattern's artist or else the artist you typed last time. Leave Artist empty for no artist.

    If a user preset with that name exists, Polytope asks whether to replace it. After saving, the pattern takes the preset's name, and it counts as unchanged until you edit it.

    User presets are kept inside Polytope, in its Application Support folder. **Show in Finder** in the PRESETS menu opens that folder.

    ## Renaming and deleting

    The **Rename** and **Delete** submenus of the PRESETS menu list your user presets. Rename asks for a new name, and asks before it replaces another preset with that name. Delete asks first, then moves the preset to the Trash. Renaming a preset does not rename the pattern you have open.

    ## Sharing a preset

    To give a preset to someone, open it and use **Save** (Cmd+S) to write it to a .groovy file; the file keeps the artist. Whoever receives it uses **Open** (Cmd+O), then Save as Preset to keep it in their own PRESETS menu with its artist.

    ## Saving a pattern

    Click **Save** in the toolbar or press **Cmd+S**, then choose a name and a place. Pattern presets get the extension .groovy. The file's name becomes the pattern's name, shown in the window title; the next save suggests the same name. If the file cannot be written, an alert names the file and gives the reason, and the pattern keeps its old name.

    Each save asks where to save, so you can keep versions of a pattern side by side under different names.

    ## Opening a pattern

    Click **Open** in the toolbar or press **Cmd+O**, then pick a .groovy file. It replaces everything in the current pattern. If the pattern changed since it was loaded or saved, Polytope asks first, as the PRESETS menu does; an unchanged pattern is replaced without asking, and after Polytope reopens your last pattern the first Open asks once. Opening keeps playing: the pattern selected in the file plays from the next step. Opening a pattern clears the undo history and any effects you had bypassed with BYPASS. If the file cannot be read, an alert names the file and gives the reason, and your pattern is left as it was.

    ## What a pattern preset keeps

    A pattern preset holds the whole pattern:

    - Its name and, if it has one, the artist.
    - The tempo and the groove style.
    - All 16 patterns (see [Patterns](manual:patterns)) and which one is selected. For each track in each pattern: its steps, velocities and notes, its length, KEEP RUNNING or RESET AT MASTER, and its rhythm mode with the generator's settings. For each track, once for all patterns: its choke group, its engine and knobs, its effects, its level, pan, pan spread and timbre drift, mute and solo, and its name and colour.
    - The song (see [Song mode](manual:song)): its rows, with each row's pattern, repeats and track mutes, its LOOP setting, and whether PATTERN or SONG is on.
    - The four LFOs and the four trigger envelopes, with their settings and bindings.
    - The master filter, crush and stutter, the dynamics and the analog stages.

    A file saved before patterns existed opens as pattern 1, with the other 15 patterns empty, and sounds the same as before. A file saved before song mode opens with an empty song, in PATTERN mode.

    It does not keep the master volume, BYPASS, the undo history, the Export window's choices or your Preferences.

    ## Pattern presets and sound presets

    A **sound preset** is smaller: it holds one track's engine, knobs and effects, and you save and load it from the SOUND tab's Presets menu. Use sound presets to build a library of kicks, snares and basses to reuse across patterns, and pattern presets to keep whole songs. See [Sound](manual:sound).

    ## New Pattern

    **File > New Pattern** (**Cmd+N**) starts again from a blank pattern. Polytope first asks "Start a new pattern?", because this clears all 16 patterns and the song (and selects pattern 1), the sounds, effects, LFOs, envelopes, mixer and master bus. **Cancel** is the default, so Return and Escape both keep your work; click **New Pattern** to go ahead. **Init** in the PRESETS menu gives the same blank pattern, but asks only when the pattern changed since it was loaded or saved.

    The new pattern stops playback and starts from the defaults on the Session and Tracks tabs of [Preferences](manual:preferences), whatever the startup setting says. Your Preferences, the master volume and the copied track stay as they were. The undo history is cleared.

    ## Undo and redo

    **Cmd+Z** undoes the last pattern edit and **Cmd+Shift+Z** redoes it: steps, velocity, notes, track length, choke groups, rhythm changes, the row tools, pasted tracks and whole patterns. Undoing an edit made in another pattern selects that pattern (see [Patterns](manual:patterns)). Sound and FX changes are not in the history, so save a preset before big changes to a sound. See [The step grid](manual:grid) for the full list.

    Opening a pattern, loading a preset or starting a new one clears the history; there is no undo past it.

    ## The session

    When you quit, Polytope saves the current pattern as the session, with everything a pattern preset keeps. You do not need to save it yourself.

    What you see at the next launch depends on **On launch**, on the General tab of [Preferences](manual:preferences):

    - **Last pattern** (the default): the session comes back as you left it.
    - **Blank pattern**: a fresh pattern from your Session and Tracks defaults.
    - **Default preset**: a pattern preset you choose, such as a starting kit you like.

    If the session or the default preset cannot be read, Polytope starts with a blank pattern instead. The session is saved at every quit, whatever On launch is set to, so switching back to Last pattern brings back the pattern you last worked on.
    """#)
}

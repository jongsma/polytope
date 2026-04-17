# Export System -- Design Spec

**Goal:** Export patterns as WAV, AIFF, or MIDI with per-track selection, configurable length, and stem/mix modes.

**Scope:** Export dialog UI, audio renderer, MIDI writer. Not in scope: real-time recording, live export.

---

## Export Dialog

A sheet presented from the transport bar with these controls:

### Track Selection

Checkboxes per track with an "All" toggle. Each track shows its display name and a checkbox. User can select individual lanes, a subset, or everything.

### Settings

| Setting | Options | Default |
|---------|---------|---------|
| Tracks | Per-track checkboxes + All toggle | All selected |
| Format | WAV 16-bit, WAV 24-bit, AIFF 16-bit, AIFF 24-bit, MIDI | WAV 16-bit |
| Steps | 16, 32, 64, custom | 16 (current step count) |
| Repetitions | 1-16 | 1 |
| Export mode | Mix, Stems | Mix |
| Bypass FX | On/Off | Off |

### Export Button

Opens NSSavePanel:
- **Mix mode:** file picker (single file output)
- **Stems mode:** folder picker (one file per selected track, named `trackname.wav`)
- **MIDI:** file picker (`.mid` extension)

iCloud Drive is accessible via the standard NSSavePanel sidebar.

---

## Audio Export

### Render Flow

1. Create an offline render buffer at 44100 Hz
2. Calculate total samples: `(steps * repetitions) * samplesPerStep`
3. For each selected track:
   - Walk through each step in the pattern
   - If step is active: mix in the track's cached sample at the correct time offset
   - Apply velocity and gain per step
   - Apply groove offsets for timing
   - Apply per-voice panning for multi-stem tracks
4. **Mix mode:** sum all selected tracks into one stereo buffer
5. **Stems mode:** keep each track as a separate stereo buffer
6. **Bypass FX off:** apply master bus processing (when FX are implemented)
7. **Bypass FX on:** skip all effects, export raw synth output
8. Write to file

### Audio Format

- WAV: standard RIFF/WAVE, PCM
- AIFF: standard AIFF, PCM
- Both support 16-bit and 24-bit
- Sample rate: 44100 Hz
- Channels: stereo (2)

### File Naming (Stems)

Each stem file is named: `{export_name}_{trackname}.{ext}`

Example: user saves as "mybeat" in stems mode:
```
mybeat_kick.wav
mybeat_snare.wav
mybeat_hihat.wav
```

---

## MIDI Export

### Note Mapping

**Percussion tracks:** GM drum map

| Track | MIDI Note | GM Name |
|-------|-----------|---------|
| kick | 36 | Bass Drum 1 |
| snare | 38 | Acoustic Snare |
| hihat | 42 | Closed Hi-Hat |
| openhat | 46 | Open Hi-Hat |
| clap | 39 | Hand Clap |

**Tonal tracks:** Use the pitch editor note converted to MIDI note number. C2=36, D2=38, etc. Map from `Const.bassNotes` frequencies to nearest MIDI note.

### Event Generation

- Each active step = note-on at step time, note-off just before next step
- Velocity from the track's velocity array (scaled to 0-127)
- Tempo from BPM setting
- Groove offsets applied as tick offsets

### File Format

- Standard MIDI File (SMF)
- **Mix mode:** Type 0 (all tracks merged into one track)
- **Stems mode:** Type 1 (one MIDI track per selected track)
- Resolution: 480 ticks per quarter note

---

## UI Location

An EXPORT button in the TransportBar, next to SAVE/OPEN. Opens the export sheet.

---

## Files

```
Sources/GroovyBox/
  Export/
    ExportView.swift              # Export dialog sheet
    AudioExporter.swift           # WAV/AIFF render + write
    MIDIExporter.swift            # MIDI event generation + SMF write
  Views/
    TransportBar.swift            # Add EXPORT button
  ContentView.swift               # Present export sheet
Tests/GroovyBoxTests/
    ExportTests.swift             # Audio render + MIDI generation tests
```

---

## Testing

- Audio render produces correct sample count for given steps/repetitions
- Audio render with single track matches expected energy
- Stems mode produces one buffer per selected track
- MIDI export generates correct note-on/off events per step
- MIDI percussion mapping matches GM drum map
- MIDI tonal mapping converts note_hz to correct MIDI note
- WAV/AIFF file headers are valid

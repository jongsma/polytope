# UI Redesign — Design Spec

**Goal:** Redesign the groovy.swift interface with a hardware-inspired aesthetic, touch-friendly controls for iPad, and a slide-up editor panel that uses screen real estate efficiently.

**Design reference:** Paper file "Open island", page "Groovy.swift", artboards "Layout C2 -- Refined" and "Bass Pitch -- Large Thumbs".

---

## Design Principles

- **Hardware aesthetic** -- monospace font (JetBrains Mono or SF Mono), rounded pads, gradient knobs, darkest Catppuccin base (#11111b)
- **Touch-first** -- minimum 44pt tap targets, 14px+ font sizes for all labels, large knob/slider handles
- **Full-screen grid** -- the sequencer grid fills all available vertical space, pads scale with window height
- **Slide-up editor** -- bottom panel slides up over the grid, variable height per tab, drag handle to dismiss
- **Clean when closed** -- when the editor panel is collapsed, only the transport bar and full-height grid are visible

---

## Layout Structure

```
+-- Transport Bar (fixed top) ----------------------------------+
|  GROOVY.SWIFT          GRV [Swing 65%]  [120] BPM  [>]  RAND  |
+-- Sequencer Grid (fills remaining space) ----------------------+
|  KICK   [####  ##  ####  ##  ####  ##  ####  ## ]              |
|  SNARE  [    ##      ##      ##      ##        ]               |
|  HIHAT  [## ## ## ## ## ## ## ## ## ## ## ## ## ##]              |
|  OPEN   [              ##                    ##]               |
|  CLAP   [    ##              ##                ]               |
|  BASS   [##    ##    ##  ##    ##              ]               |
+-- Slide-up Editor Panel (over grid) --------------------------+
|  [drag handle]                                                 |
|  [KICK] [SNR] [HH] [OPN] [CLP] [BAS]   [SOUND] MIX REV DLY   |
|  (content varies by tab, variable height)                      |
+----------------------------------------------------------------+
```

---

## Transport Bar

- Fixed at top, single row
- Left: app title "GROOVY.SWIFT" in 20px bold peach (#fab387), letter-spacing 3px
- Right cluster (all in pill-shaped containers with #181825 background, 8px border-radius):
  - Groove selector: "GRV" label + current groove name, 14-16px
  - BPM display: large 36px light-weight number in sky blue (#89dceb), "BPM" label 12px
  - Play button: 48px green (#a6e3a1) circle with triangle icon
  - Rand button: outlined pill, 14px, #45475a border

---

## Sequencer Grid

- Fills all space between transport bar and bottom edge (or editor panel when open)
- Track labels on the left: 14px bold, right-aligned, in track color, 68px wide
- 16 step pads per track, 4px gap between pads
- Pads use `flex:1` height to fill available vertical space (scales with window)
- Pad styling:
  - Active: track color at velocity-based opacity (0.4 + velocity * 0.6)
  - Inactive: #1e1e2e (or #181825 on beat boundaries for subtle grouping)
  - Current step (playhead): 2.5px border in text color at 50% opacity
  - Border radius: 8px (rounded pad look)
- Beat markers row above grid: 4px tall bars, accent color for current step, #313244 for beat starts
- Selected track label: filled background in track color, dark text (same as editor panel pills)
- Unselected track labels: text only in track color
- Track label tap: selects track AND opens the bottom editor panel

---

## Bottom Editor Panel

### Behavior
- Slides up from the bottom edge, overlaying the grid
- Rounded top corners (16px radius)
- Drag handle at top center: 40px wide, 4px tall, #45475a
- Swipe down or tap outside to dismiss
- Variable height depending on active tab content
- When collapsed: invisible (grid takes full height)

### Track Selector Row
- Horizontal row of track pills: KICK, SNR, HH, OPN, CLP, BAS
- Active track: filled with track color, dark text
- Inactive: #1e1e2e background, track color text
- Pill size: padding 8px 16px, 13px font, 8px border-radius
- Tapping a track here switches the selected track without closing the panel

### Tab Selector
- Right-aligned in the same row as track pills
- Tabs: SOUND, MIX, REV, DLY (and PITCH when bass is selected)
- Active tab: filled with track color
- Inactive: text only in #45475a
- 12px font, padding 8px 14px

### SOUND Tab
- Row of rotary knobs for the selected track's synth parameters
- Knob size: 56px diameter, 3px border in track color
- Knob fill: radial gradient (#313244 to #1e1e2e) for 3D hardware look
- Label below each knob: 11px, #7f849c
- Knobs centered horizontally with 24px gap
- Panel height: ~180px (handle + track row + knobs + labels + padding)

### MIX Tab
- 6 horizontal sliders, one per track
- Track name label (14px, track color) on left, slider in middle, value on right
- Panel height: ~240px

### REV Tab (Reverb)
- Knobs for reverb parameters of the selected track (size, damping, send, decay)
- Same knob styling as SOUND tab but in clap/mauve color (#cba6f7)
- Panel height: ~180px

### DLY Tab (Delay)
- Knobs for delay parameters (time, feedback, send, mix)
- Same knob styling in kick/peach color (#fab387)
- Panel height: ~180px

### PITCH Tab (Bass only)
- Only visible when the BASS track is selected
- 16 vertical sliders aligned with the step grid columns
- Each slider represents one step's bass note (C through B within the selected octave)

#### Vertical Slider Design
- Slider track: full-height rounded rectangle (#1e1e2e), 10px border-radius
- Slider thumb: 32px tall, fills slider width minus 8px (4px inset each side), #a6e3a1, 8px border-radius
- Note label on thumb: 15px bold, #11111b (dark on green)
- Thumb position maps to note: C at bottom, B at top, 7 positions total
- Inactive steps (bass not triggered): slider track at 30% opacity, no thumb
- Y-axis note labels on the left: C D E F G A B, 13px, #585b70

#### Octave Range Selector
- Three toggle buttons: C1-B1, C2-B2, C3-B3
- Active range: #a6e3a1 background, dark text
- Switches all sliders to that octave range
- 14px font, padding 8px 16px

#### Fill All Button
- Outlined button, copies the last-edited step's note to all active bass steps
- Useful for quickly setting a root note

- Panel height: ~340px (taller to give sliders enough vertical range)

---

## Color Palette (Catppuccin Mocha)

| Token | Hex | Usage |
|-------|-----|-------|
| base | #11111b | App background (darkest) |
| mantle | #181825 | Transport pills, editor panel bg |
| surface0 | #1e1e2e | Inactive pads, slider tracks |
| surface1 | #313244 | Borders, beat markers |
| surface2 | #45475a | Drag handle, inactive tab text |
| overlay1 | #7f849c | Knob labels |
| subtext0 | #585b70 | Secondary labels |
| text | #cdd6f4 | Primary text |
| kick/accent | #fab387 | Peach |
| snare | #f9e2af | Yellow |
| hihat | #89dceb | Sky |
| openhat | #74c7ec | Sapphire |
| clap | #cba6f7 | Mauve |
| bass | #a6e3a1 | Green |
| destructive | #f38ba8 | Red (stop button) |

---

## Font

- Primary: JetBrains Mono (or SF Mono as fallback on Apple platforms)
- All labels: minimum 11px, most at 13-14px
- BPM display: 36px light weight
- App title: 20px bold, 3px letter-spacing

---

## iPad Considerations

- All tap targets minimum 44x44pt
- Knobs: drag gesture with vertical axis (drag up = increase)
- Vertical sliders: drag gesture, snaps to nearest note
- Editor panel: swipe-up gesture from bottom edge to open, swipe-down to dismiss
- Grid pads: tap to toggle, no drag-to-paint (avoids accidental triggers)
- Transport controls: large enough for thumb operation

---

## States Not Shown in Mockups

- **Playing state**: playhead column highlighted with border on current step across all tracks
- **Empty pattern**: all pads in inactive color, prompt text "Tap RAND or tap pads to start"
- **Loading state**: transport bar visible, grid area shows centered spinner with "Initializing Python bridge..."
- **Editor panel collapsed**: fully hidden, grid takes 100% of space below transport

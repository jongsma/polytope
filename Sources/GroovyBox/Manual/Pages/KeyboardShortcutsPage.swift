extension ManualPage {
    static let keyboardShortcuts = ManualPage(id: "keyboard-shortcuts", part: .using, title: "Keyboard shortcuts", markdown: #"""
    # Keyboard shortcuts

    Every keyboard shortcut in Polytope, by area. Cmd is the Command key, Option the Option key.

    ## Menus and windows

    | Keys | Action |
    | --- | --- |
    | Cmd+N | New Session: start again from a blank session, after asking |
    | Cmd+O | Open a saved pattern |
    | Cmd+S | Save the pattern |
    | Option+Cmd+S | Save as Preset |
    | Cmd+E | Export the pattern (not while an export runs) |
    | Cmd+R | Record or stop recording (not while typing) |
    | Cmd+Shift+M | Show or hide the mixer |
    | Cmd+Shift+L | Open the LFO Routing window |
    | Cmd+, | Open Preferences (Polytope > Settings...) |
    | Option+Cmd+? | Open this manual |

    ## Edit menu

    These act on the selected track, or on the selected pattern where it says so. While you type in a text field, such as a track name, they work on the text instead.

    | Keys | Action |
    | --- | --- |
    | Cmd+Z | Undo the last pattern edit |
    | Cmd+Shift+Z | Redo |
    | Cmd+C | Copy Track: its rhythm and the sound |
    | Cmd+V | Paste Track onto the selected track (the sound too, unless Track paste is Rhythm only) |
    | Cmd+Delete | Clear Track: empty the selected track |
    | Option+Cmd+C | Copy Pattern: the whole selected pattern |
    | Option+Cmd+V | Paste Pattern over the selected pattern |
    | Option+Cmd+Delete | Clear Pattern: empty the whole selected pattern |
    | Cmd+[ | Select the previous pattern (wraps around) |
    | Cmd+] | Select the next pattern (wraps around) |
    | Cmd+Return | Queue the selected pattern (while playing; does nothing in SONG mode) |
    | Cmd+Shift+K | Song Mode: switch between PATTERN and SONG |
    | Cmd+X | Cut (text fields only) |
    | Cmd+A | Select All (text fields only) |

    See [The step grid](manual:grid) for what copy, paste and clear keep, and [Patterns](manual:patterns) for the pattern pads.

    ## Song panel

    These work while the song panel has the keys: click a row first. See [Song mode](manual:song).

    | Keys | Action |
    | --- | --- |
    | Up / Down | Select the row above or below |
    | Option+Up / Option+Down | Move the selected row |
    | Left / Right | The row's pattern, one down or up |
    | - and = (or +) | The row's repeats, one down or up |
    | 1 to 6 | Mute or unmute that track in the row |
    | Return | Insert a row after the selected one |
    | D | Duplicate the row |
    | Delete or Forward Delete | Delete the row |
    | L | Switch LOOP |

    ## Transport

    | Keys | Action |
    | --- | --- |
    | Space | Play or stop |
    | T | Tap tempo: press on each beat |
    | Return or Tab | Set the tempo you typed into BPM |
    | Escape | Leave the BPM field without changing the tempo |

    ## Step grid

    These work while the grid has focus and no text field is being edited. The grid leaves keys held with Cmd to the menus.

    | Keys | Action |
    | --- | --- |
    | Up / Down | Select the track above or below (wraps around) |
    | Left / Right | Move the step cursor; at the edge it turns the page |
    | Return | Turn the step under the cursor on or off |
    | Shift-click | Hold a step that is on, for the VELOCITY knob |
    | Shift-drag on a step | Hold it and move every held step's velocity up or down by the same amount |

    During playback with FOLLOW on, Left and Right wrap within the visible page instead of turning it. See [The step grid](manual:grid).

    ## Escape

    Escape closes one thing at a time, in this order:

    1. Cancels LFO assign mode.
    2. Lets held steps go.
    3. Closes the Export sheet.
    4. Closes the editor.

    ## Knobs

    Click a knob or press Tab to reach it, then use the arrow keys. Tab and Shift+Tab move to the next or previous knob. Each press moves the knob by a share of its whole travel. Knobs with whole-number steps, such as LENGTH and VELOCITY, move one step per press, with or without Shift or Option.

    | Keys | Action |
    | --- | --- |
    | Up or Right | Turn up by 1% |
    | Down or Left | Turn down by 1% |
    | Shift+arrow | Fine: 0.1% |
    | Option+arrow | Coarse: 10% |
    | Double-click | Reset: most knobs go to the middle of their range, LENGTH to the default track length, VELOCITY to 100 (when Reset on double-click is on in Preferences) |
    | Option-drag | Change the amount of the lowest-numbered LFO driving the knob (or, if no LFO drives it, the lowest-numbered envelope), without moving the knob |

    ## LFO assign mode

    While a banner at the top of the window reads "Assigning" and the LFO or envelope you picked, such as "Assigning LFO 1" or "Assigning ENV 2", click a knob with a green ring to bind it. Escape, or the X in the banner, cancels without binding. See [LFO routing](manual:lfo-routing).

    ## Track name and colour

    Double-click a track name, or right-click it and choose Edit Track..., to open the name and colour box.

    | Keys | Action |
    | --- | --- |
    | Return | Save the new name and close |
    | Escape | Close without saving the name |

    ## What's New window

    Return closes the window.
    """#)
}

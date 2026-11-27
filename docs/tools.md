# Tool reference

[Overview](../README.md) · [Setup](setup.md) · [Tools](tools.md) · [Repeats & drum charts](drum-charts.md) · [Skills](skills.md) · [Development](development.md) · [Troubleshooting](troubleshooting.md)

Bars are named as printed in the score, the way the user names them, and staff indices are 0-based throughout. Ranges are inclusive (`start_measure`..`end_measure`, `first_staff`..`last_staff`). A pickup bar is bar 0. A number printed on two bars (a split bar, or a section that counts from 1 again) is `12a` and `12b`; a bare `12` is then refused with a question. A bar that isn't printed (e.g. 10 after `number_bars_as_played` jumps from 8 to 17) is refused with the score's numbering. Tools reply in printed bars too; positions in the score stay inside the server.

Repeats, drum charts and drum notation have [their own page](drum-charts.md).

## Reading the Score
- `get_score(start_measure, end_measure, staves, format)` - Read the score as LilyPond (`format="json"` for the raw analysis), 16 measures at a time by default, optionally only some staves. Each staff is reported with its instrument name, and markings such as dynamics, hairpins, clefs, key signatures, lyrics, and chord symbols are listed per measure, along with the measure's own markers (Segno, Coda, To Coda, Fine), jumps (D.S. al Coda…) and line, page and section breaks. A chord symbol imported from MusicXML shows as `Harmony (name not readable: save the score, close it and open it again; saving alone is not enough)` until then
- `render(page, measures)` - Show the score as MuseScore engraves it, as an image, to check layout that the text can't show: overlapping chord symbols, marker placement, system breaks, spacing. `page=N` gives a whole page (default page 1), fitted to 1568 px; `measures="5-8"` crops those bars at 25 px per staff space, with everything attached to them (chord symbols, texts, lyrics, markers such as a To Coda past the barline) and a small margin, as they stand on their systems: the systems are cut in one piece per page (what stands between them shows once, and nothing of the systems above and below), and their other bars are left blank. Bars inside a multi-measure rest can't be cropped; render their page instead. `measures` names bars as printed in the score, and so does the caption
- `save_score(score_path, overwrite=False, reopen=True)` - Make sure the open score is saved in a file at exactly `score_path` (`.mscz` or `.mscx`, in an existing folder). A score that already has a file is saved there silently, after checking its score identity and shape; if `score_path` is another file, that file is copied to it (a lossless Save As, and a different existing file is only replaced with `overwrite=True`). A brand-new score has no file: it is exported as MusicXML, converted to a score file with MuseScore's command line (found through `MUSESCORE_BIN` or the usual install locations) and reopened from that file, so later saves are silent and lossless. That first save goes through MusicXML, so a few MuseScore-only details (highlights, boxed labels) may be lost; the reply says so. It never opens a Save dialog. The file tools (`set_score_header`, `set_end_notes`, `apply_measure_repeats`, ...) need the score to have a file: call `save_score` first for a new score
- `open_score(path)` - Save and identify the current score, then close it and open an explicit existing `.mscz` or `.mscx` path in the same plugin window. If opening fails, the current score is reopened as a fallback
- `export_score(path, format, overwrite)` - Export to an explicit matching `.pdf`, `.svg`, `.png`, `.mxl`, or `.musicxml` path. Existing files are preserved unless `overwrite=true`. The plugin's `writeScore` route does not support `.mscz` or `.mscx` writes, so those formats are refused
- `ping_musescore()` - Test connection to MuseScore
- `connect_to_musescore()` - Establish WebSocket connection
- `get_musescore_capabilities()` - Report MuseScore application/plugin versions and boolean capabilities for version-gated features

## Playback
- `play_score` - Dispatch MuseScore playback from its current playback position. The plugin confirms dispatch, not audible output.
- `stop_playback` - Dispatch the MuseScore stop action. Playback state is not readable through the plugin API.
- `rewind_playback` - Dispatch rewind to the beginning. Arbitrary seeking is not exposed by MuseScore 4.7's plugin API.

## Score Files
- `save_score(score_path, overwrite, reopen)` - Persist the open score at exactly this `.mscz`/`.mscx` path: a silent save (plus a copy for Save As) if the score has a file, otherwise a MusicXML export converted by MuseScore's command line and reopened. Creates the file the file tools need.
- `get_score_path()` - Find the score's file by its score identity, without saving: `path` (`""` if none), `saved`, `candidates`.
- `open_score(score_path)` - Open an explicit `.mscz` or `.mscx` score path.
- `export_score(score_path, format, overwrite)` - Export the open score to an explicit PDF, SVG, PNG, MusicXML, or MXL path.

## Navigation & Cursor Control
- `get_cursor_info()` - Get current cursor position and selection info
- `go_to_measure(measure)` - Select a measure on every staff and move the cursor to its first beat on staff 0. The next cursor tool (`add_note`, `add_rest`, `add_lyrics`, `set_time_signature`...) acts there; follow with `next_staff()` to write on another staff
- `go_to_beginning_of_score()` / `go_to_final_measure()` - Navigate to start/end; `go_to_final_measure` selects the last measure on every staff, as `go_to_measure` does
- `next_element()` / `prev_element()` - Move cursor element by element
- `next_staff()` / `prev_staff()` - Move between staves; at the last or first staff they fail with an error, as `next_element()` and `prev_element()` do at the end or start of the score
- `select_current_measure()` - Select the whole measure the cursor is in, on every staff (the cursor moves to its first beat on staff 0)
- `select_custom_range(start_tick, end_tick, start_staff, end_staff)` - Slicing tool to extract cross-measure, multi-staff phrasing. `end_staff` is exclusive, so staff 2 alone is `start_staff=2, end_staff=3`

Navigation results come back as LilyPond with measure, beat and staff metadata.

## Polyphony & LilyPond Integration
- **Temporal Rhythm Padding**: Voices with gaps or rests automatically receive LilyPond spacer sequences (`s4.`) to hold their mathematical place accurately.
- **Concurrent Voice Rendering**: Full 4-voice (`\voiceOne`, `\voiceTwo`, etc.) arrays correctly structured and sharded per staff for advanced Agent processing.
- **Bar markers**: every bar ends with a bar check and a `% bar N` comment, N as printed in the score, so bars are easy to compare.

## Note & Rest Creation
- `add_note(pitch, duration, advance_cursor_after_action, add_to_chord)` - Add notes with MIDI pitch. Sequential notes write a melody; set `add_to_chord=True` to stack a pitch on the current chord. Advancing moves the cursor past the whole note, also when MuseScore splits it into tied notes at a barline, and at the end of the score a measure is appended so the next note has a place.
- `add_tie(pitches)` - Tie notes of the chord at the cursor to the same pitches in the next chord. By default every pitch that is in both chords is tied; pass `pitches` to tie only some (e.g. `[60, 64]` ties C and E of C–E–G into C–E–A). The cursor then moves to the second chord, so calling it again continues a tie chain. Write both chords completely before tying: MuseScore treats tied chords as one, so a pitch added afterwards with `add_to_chord` is also added, tied, to the first chord. Fails without changing the score when no pitch can be tied. `get_score` shows ties as `~` in LilyPond and as `tieForward`/`tieBack` per note in JSON.
- `add_tied_note(duration, pitches, extra_pitches, advance_cursor_after_action)` - Write the next note or chord tied to the chord before the cursor, like `+` in MuseScore's note input. By default every pitch of the chord before is continued; `pitches` ties only some, and `extra_pitches` adds new pitches to the chord without a tie (C–E–G into C–E–A: `pitches=[60, 64], extra_pitches=[69]`). A note longer than the rest of the bar is split at the barline into tied notes.
- `add_rest(duration, advance_cursor_after_action)` - Add rests
- `add_tuplet(duration, ratio, advance_cursor_after_action)` - Add an empty tuplet (triplets, etc.); `duration` is its total length, e.g. a quarter for a triplet of eighths. By default the cursor stays on its first slot, so the following `add_note` calls fill it slot by slot; with `advance_cursor_after_action=True` it moves past the whole tuplet
- `add_lyrics(lyrics, verse)` - Add lyric syllables to consecutive notes from the cursor, one entry per note (rests are skipped). End a syllable with `-` to hyphenate it to the next one; use `"_"` for a note that holds the previous syllable (a melisma), which then gets an extender line. For example, "Glo-ri-a" sung over five notes, with "ri" held for three: `["Glo-", "ri", "_", "_", "a"]`

## Core Notation Editing
- `add_dynamic(dynamic)` - Add a dynamic such as `p`, `mf`, or `ff` at the cursor
- `add_hairpin(hairpin)` - Add a `crescendo` or `diminuendo` across the current selection
- `set_clef(clef)` - Add a visible clef change (`treble`, `treble_8vb`, `treble_8va`, `bass`, `bass_8vb`, `bass_8va`, `alto`, `tenor`, `soprano`, `mezzo_soprano`, `baritone`, `percussion`, or `tab`)
- `set_key_signature(fifths, mode)` - Set one idempotent, system-wide key signature from -7 to 7 fifths in `major` or `minor` mode
- `get_key_signature(measure)` - Read the effective key signature at a bar or the cursor
- `add_tremolo(slashes, kind)` - Add a single-chord tremolo (1–4 slashes)
- `add_grace_note(pitch, kind, slash)` - Add a grace note (`acciaccatura`, `appoggiatura`, `grace4`, `grace16`, `grace32`, etc.) to the chord at the cursor
- `set_ghost_note(ghost)` - Mark or unmark the selected note(s) as ghost notes (parenthesized noteheads)
- `respell_notes(mode)` - Respell selected notes enharmonically (`auto`, `sharps`, or `flats`)
- `add_ornament(ornament)` - Add an ornament (trill, mordent, turn, etc.) at the cursor
- `set_note_head_type(head_type)` - Set the note head type of selected notes
- `set_barline(measure, barline_type)` - Set the barline type at the end of a measure
- `add_pedal(pedal_type, start_measure, end_measure, staff)` - Add a pedal marking at the cursor or over a measure range
- `add_ottava(ottava, start_measure, end_measure, staff)` - Add an ottava line at the cursor or over a measure range
- `add_breath_mark(measure, kind, staff, chord_index, score_path)` - Add a breath mark or caesura in a bar (writes into the score file and reloads)
- `add_arpeggio(kind)` - Add an arpeggio to the chord at the cursor
- `add_glissando(measure, kind, staff, chord_index, text, score_path)` - Add a straight or wavy glissando between chords (writes into the score file and reloads)
- `add_fermata(kind, placement)` - Add a fermata at the cursor, above or below the staff
- `edit_note(pitch, duration)` - Edit the pitch and/or duration of exactly one selected single-note chord
- `transpose_selected_notes(semitones)` - Transpose notes in the current selection by a chromatic interval

## Measures, Time & Tempo
- `insert_measure()` - Insert measure at current position
- `append_measure(count)` - Add measures to end of score
- `delete_selection(measure)` - Delete current selection or specific measure
- `delete_measures(start_measure, end_measure)` - Remove whole measures on every staff (later measures are renumbered; works with multi-measure rests on, and reports an error if MuseScore deleted fewer measures)
- `set_time_signature(numerator, denominator)` - Change time signature
- `set_tempo(bpm, measure, text, beat_unit)` - Add a tempo marking (BPM and/or text) at the cursor or at a measure
- `add_gradual_tempo_change(start_measure, end_measure, text, staff)` - Add a gradual tempo change line (`rit.`, `accel.`, etc.) over a measure range
- `undo()` - Undo last action
- `redo()` - Redo last undone action

## Staves & Instruments
- `add_instrument(instrument_id)` - Add a staff/instrument
- `get_staff_metadata(staff)` - Read the part/instrument identity, drum status, and visibility for one staff
- `set_staff_visibility(staff, visible)` - Show or hide notation for one staff; this is not playback mute
- `list_parts()` - List parts with names, instrument IDs, drum status, and staff ranges
- `set_staff_mute(staff, mute)` - Mute or unmute a staff
- `set_instrument_sound(staff, instrument_id)` - Change a staff's sound
- `set_instrument_transposition(staff, instrument_id, transpose_diatonic, transpose_chromatic, instrument_name, score_path)` - Safely edit the written-to-sounding transposition of the exact Part/Instrument owning a staff in the score file; backs up and reloads the score, and reports missing XML fields as warnings
- `set_staff_metadata(staff, part_name, short_name, track_name, score_path)` - Update saved staff/part display names, backing up and reloading the score

## Highlighting & Coloring
- `highlight_notes(start_measure, end_measure, first_staff, last_staff, drums, pitches, start_beat, end_beat, color, opacity)` - Highlighter-pen box around individual hits: as wide as the note, as tall as the whole staff (taller if the note sits above or below it). Pick notes in a chord by drum name (`drums=["crash"]`, `["kick", "snare"]`, `["hi-hat"]`, `["ride"]`, `["tom"]`) or MIDI pitch. Hits close enough to touch share one box
- `highlight_symbols(start_measure, end_measure, first_staff, last_staff, kinds, mode, color, opacity, clear)` - Time signatures, repeat barlines (with their dots) and measure-repeat signs: a pastel light-blue box around each (`mode="highlight"`) or the symbol itself recolored (`mode="color"`)
- `highlight_markings(start_measure, end_measure, first_staff, last_staff, types, color, opacity)` - Translucent box behind each dynamic, hairpin, clef, key signature, or other marking (staff text, tempo...)
- `highlight_bars(start_measure, end_measure, first_staff, last_staff, color, opacity, start_beat, end_beat)` - Full-height band over whole bars of a staff, following the bars across line breaks
- `add_label(measure, text, staff, background, border)` - Label in a colored box at a measure, e.g. "Groove x7" or "Fill"
- `set_score_header(title, subtitle, composer, lyricist, part_name, score_path)` - Tidy the title frame, e.g. subtitle "Drum chart" and a short part name ("Drums") instead of a long one that runs into the title
- `set_end_notes(lines, heading, score_path)` - Print notes after the last bar, e.g. how the chart differs from the original, so they end up in the PDF
- `set_song_structure(rows, heading, song, artist, score_path)` - Print the song structure (song and artist, then section, bar count, groove, fills) as a table on its own page at the end
- `add_text(measure, text, staff, beat, font_size, italic, bold, color, placement, kind)` - Free text with its own look; `font_size` is the unified parameter name
- `color_range(start_measure, end_measure, first_staff, last_staff, color, voices, start_beat, end_beat)` / `clear_color(...)` - Recolor the notes and rests themselves (grace notes such as flams included), or reset them to black
- `clear_highlights(start_measure, end_measure, first_staff, last_staff, kinds)` - Remove highlight boxes and bands, marking boxes and labels (note colors are reset with `clear_color`)
- `remove_annotations(start_measure, end_measure, first_staff, last_staff, kinds, contains, exact, beat)` - Remove dynamics, hairpins, clefs, key signatures, lyrics, texts, labels, rehearsal marks, tempo markings, voltas, markers (Segno, Coda, To Coda, Fine), jumps (D.C., D.S.…), chord symbols or breaks, optionally only those containing (or equal to) a given text, e.g. the `**` marks, or only what is on one beat of each bar (`beat=3`; markers, jumps, voltas and breaks have no beat and stay)

Everything these tools add can be taken off again, so a chart can be refined step by step; the drum-chart skill lists how to undo each step.

| To mark... | Use |
|---|---|
| Single hits or notes (e.g. crashes) | `highlight_notes` |
| Time signatures, repeat signs | `highlight_symbols` |
| Dynamics and other markings | `highlight_markings` |
| Whole bars | `highlight_bars` |
| A named section | `add_label` or `add_rehearsal_mark` |
| Segno, Coda, To Coda, Fine, D.C., D.S. | `add_marker` |
| A cue or note to the player | `add_text` |
| The notes' own color | `color_range` |

`start_beat`/`end_beat` limit coloring and highlighting to part of a bar: `start_beat=3, end_beat=4` covers beats 3 and 4, and `3.5` means the "and" of beat 3. A beat follows the time signature's denominator (a quarter in 4/4, an eighth in 6/8). Highlight boxes are sized to the layout at the moment they are drawn; after big layout changes, clear them and highlight again.

## Chord Symbols
- `set_chord_symbol(measure, chord, beat, staff)` - Set the chord symbol on a beat (default beat 1, staff 0): adds one, or changes the one there and returns its old name under `replaced`. MuseScore reads the name as when typed (`Bb7`, `F#m7b5`, `C/E`). On a beat that no note or rest starts on (inside a half note, say), a chord symbol already there can be changed, but a plugin can't add a new one: that is refused, with the beats that have one, and the user can add it in MuseScore by hand
- `move_chord_symbol(measure, to_measure, beat, to_beat, staff)` - Move a chord symbol, keeping its name (MuseScore can only delete and add it again, so a moved chord symbol loses any position or font set on it by hand). Chord symbols imported from MusicXML have no readable name until the score is saved, closed and opened again (saving alone is not enough; `get_score` says so); those are refused, so ask the user for the name and use `set_chord_symbol` instead. A target beat that already has a chord symbol, or that no note or rest starts on, is refused too
- Remove chord symbols with `remove_annotations(kinds=["chord_symbols"])`; `contains="G7", exact=True` removes only the G7s, `start_measure=26, end_measure=26, beat=3` only the one on beat 3 of bar 26 (also when its name is not readable)

## Element Properties
- `find_elements(kinds, start_measure, end_measure, first_staff, last_staff, beat, contains, exact)` - Find chord symbols, markers, jumps, texts, boxed labels, rehearsal marks and tempo markings (the whole score by default), each with its bar, beat, staff, text and the properties `set_properties` changes: `placement`, `align`, `fontSize` and `offset` (`[x, y]` in staff spaces, y downwards). Markers and jumps belong to the bar and have no beat
- `set_properties(... same selection ..., placement, align, font_size, offset, move_by, reset)` - Change every element `find_elements` finds with the same selection, e.g. all chord symbols of bars 9-16 one space down (`kinds=["chord_symbols"], start_measure=9, end_measure=16, move_by=[0, 1]`). `offset` replaces the offset, `move_by` adds to it, `reset` puts properties back to the style's value. When `placement` changes, MuseScore also takes the style's offset for that side, and `move_by` is added after that. Refused when nothing matches; the reply lists the elements as they are afterwards

## Layout
- `add_break(measure, kind)` - End a system (`line`, the default), page or section after a bar, as from the Breaks & spacers palette. A break of that kind the bar already has is refused. `get_score` lists breaks under `[Markings]`
- `set_measures_per_system(per_system, start_measure, end_measure, method)` - The same number of bars on every system over a range (the whole score by default). `method="locks"` (default) works as Format → Measures per system: system locks, which keep each system's bars when bars before them change. `method="breaks"` puts a system break after every N bars instead (none after the last bar of the score). Either way the range's system breaks and locks are removed first, so the result is exactly N bars a system; `per_system=0` only removes them, back to MuseScore's own layout. Page and section breaks stay. The reply's `systems` gives each system's first and last bar as laid out afterwards
- `set_measure_stretch(stretch, start_measure, end_measure)` - Make bars wider or narrower, as Format → Stretch does: 1 is MuseScore's own width, 1.5 half as wide again
- Remove breaks with `remove_annotations(kinds=["breaks"])`

## Score Style
- `get_layout(keys)` / `set_layout(styles)` - Read or change layout-related style keys through the validated style API; unsupported keys are reported or refused
- `get_style(keys)` - Read style settings (Format → Style) by MuseScore's internal key, e.g. `createMultiMeasureRests`; keys MuseScore doesn't have are listed under `unknown`
- `set_style(styles)` - Change style settings, given as `{key: value}`. An unknown key is refused (the settings before it stay applied), and each value is returned as MuseScore reads it back

## Batch Operations
- `processSequence(sequence)` - Execute multiple plugin commands in one call (camelCase action names, see the tool description). The first step that fails stops the sequence and is reported as an error naming the step; the steps before it stay applied

## Complete Tool Registry

The table below is the complete public registry. The detailed descriptions above are grouped by use case.

| Tool |
|---|
| `connect_to_musescore` |
| `ping_musescore` |
| `get_musescore_capabilities` |
| `get_score` |
| `render` |
| `save_score` |
| `get_score_path` |
| `open_score` |
| `export_score` |
| `play_score` |
| `stop_playback` |
| `rewind_playback` |
| `get_cursor_info` |
| `go_to_measure` |
| `go_to_final_measure` |
| `go_to_beginning_of_score` |
| `next_element` |
| `prev_element` |
| `next_staff` |
| `prev_staff` |
| `select_current_measure` |
| `select_custom_range` |
| `add_note` |
| `add_tie` |
| `add_tied_note` |
| `add_rest` |
| `add_tuplet` |
| `add_lyrics` |
| `add_dynamic` |
| `add_hairpin` |
| `set_clef` |
| `set_key_signature` |
| `get_key_signature` |
| `add_tremolo` |
| `add_grace_note` |
| `set_ghost_note` |
| `respell_notes` |
| `edit_note` |
| `transpose_selected_notes` |
| `insert_measure` |
| `append_measure` |
| `delete_selection` |
| `delete_measures` |
| `undo` |
| `redo` |
| `add_instrument` |
| `get_staff_metadata` |
| `set_staff_visibility` |
| `list_parts` |
| `set_staff_mute` |
| `set_instrument_sound` |
| `set_instrument_transposition` |
| `set_staff_metadata` |
| `set_time_signature` |
| `set_tempo` |
| `add_gradual_tempo_change` |
| `get_style` |
| `set_style` |
| `get_layout` |
| `set_layout` |
| `find_repeated_measures` |
| `set_repeat_barlines` |
| `add_volta` |
| `prepare_measure_repeat` |
| `color_range` |
| `clear_color` |
| `highlight_bars` |
| `highlight_notes` |
| `highlight_symbols` |
| `highlight_markings` |
| `add_text` |
| `remove_annotations` |
| `add_label` |
| `clear_highlights` |
| `label_section_counts` |
| `song_structure` |
| `find_groove_sections` |
| `apply_measure_repeats` |
| `set_score_header` |
| `set_end_notes` |
| `set_song_structure` |
| `restore_backup` |
| `collapse_to_repeat` |
| `simplify_roll` |
| `add_articulation` |
| `add_slur` |
| `add_ornament` |
| `set_note_head_type` |
| `set_barline` |
| `add_pedal` |
| `add_ottava` |
| `add_breath_mark` |
| `add_arpeggio` |
| `add_glissando` |
| `add_fermata` |
| `remove_articulations` |
| `beam_over_rests` |
| `ghost_notes` |
| `make_part_score` |
| `add_rehearsal_mark` |
| `set_chord_symbol` |
| `move_chord_symbol` |
| `add_break` |
| `set_measures_per_system` |
| `find_elements` |
| `set_properties` |
| `set_measure_stretch` |
| `add_marker` |
| `number_bars_as_played` |
| `set_measure_number` |
| `processSequence` |

## Version requirements

MuseScore 4.7+ is required; MuseScore 3 is not supported. CI runs the full test suite on MuseScore 4.7.0 and on the latest release.

The MuseScore Handbook `llms.txt` currently contains stale MuseScore 3 metadata. This project follows the supported MuseScore 4.7+ runtime and does not use that metadata as a version requirement.

| Feature | MuseScore |
|---|---|
| All tools | 4.7+ |
| `add_volta` | Works on 4.7.6; if no volta appears on another version, undo and use the palette: the bars are left selected |

## Examples

These show the tool calls Claude makes; in practice you just describe what you want.

### Creating a Simple Melody

```python
await go_to_beginning_of_score()

# Add notes (MIDI pitch: 60=C, 62=D, 64=E, etc.)
await add_note(60, {"numerator": 1, "denominator": 4}, True)  # Quarter note C
await add_note(64, {"numerator": 1, "denominator": 4}, True)  # Quarter note E
await add_note(67, {"numerator": 1, "denominator": 4}, True)  # Quarter note G
await add_note(72, {"numerator": 1, "denominator": 2}, True)  # Half note C

# Add lyrics to those four notes
await go_to_beginning_of_score()
await add_lyrics(["Do", "Mi", "Sol", "Do"])
```

### Batch Operations

```python
# Use sequence processing for complex operations
sequence = [
    {"action": "goToBeginningOfScore", "params": {}},
    {"action": "addNote", "params": {"pitch": 60, "duration": {"numerator": 1, "denominator": 4}, "advanceCursorAfterAction": True}},
    {"action": "addNote", "params": {"pitch": 64, "duration": {"numerator": 1, "denominator": 4}, "advanceCursorAfterAction": True}},
    {"action": "addRest", "params": {"duration": {"numerator": 1, "denominator": 4}, "advanceCursorAfterAction": True}}
]
await processSequence(sequence)
```

### Marking Up a Score

```python
await highlight_notes(start_measure=1, end_measure=94, drums=["crash"])     # every crash hit
await highlight_symbols(kinds=["repeat_barlines", "time_signatures"])       # pastel light blue
await highlight_markings(types=["Dynamic"])                                 # f, mf, ff
await color_range(start_measure=13, first_staff=19, last_staff=19,
                  start_beat=3, end_beat=4, color="#2ca02c")               # a fill on beats 3-4
await add_label(measure=6, text="Groove x7")
await clear_highlights()                                                    # remove them all again
```

## MIDI Pitch Reference

Common MIDI pitch values for reference:
- **Middle C**: 60
- **C Major Scale**: 60, 62, 64, 65, 67, 69, 71, 72
- **Chromatic**: C=60, C#=61, D=62, D#=63, E=64, F=65, F#=66, G=67, G#=68, A=69, A#=70, B=71
- **Drums (General MIDI)**: kick 36, snare 38, closed hi-hat 42, open hi-hat 46, crash 49/57, ride 51, toms 41-50

## Duration Reference

Duration format: `{"numerator": int, "denominator": int}`
- **Whole note**: `{"numerator": 1, "denominator": 1}`
- **Half note**: `{"numerator": 1, "denominator": 2}`
- **Quarter note**: `{"numerator": 1, "denominator": 4}`
- **Eighth note**: `{"numerator": 1, "denominator": 8}`
- **Dotted quarter**: `{"numerator": 3, "denominator": 8}`

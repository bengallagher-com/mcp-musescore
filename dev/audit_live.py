"""Exercise every MCP tool against a live MuseScore and report what works.

Run with MuseScore open on an *empty* score and the plugin started:

    .venv/bin/python dev/audit_live.py [group ...]

Groups: read notes notation structure format staff playback file risky.
Default is every group except "risky" (tremolo and grace notes, the tools that crashed MuseScore).
After each call the plugin is pinged; if it stops answering, the audit stops
and names the last tool, so a crash is attributed to the right call.
"""

import asyncio
import json
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from fastmcp import Client  # noqa: E402

import server  # noqa: E402

Q = {"numerator": 1, "denominator": 4}
E = {"numerator": 1, "denominator": 8}
RESULTS = []


class Crashed(Exception):
    pass


async def alive(client):
    try:
        res = await client.call_tool("ping_musescore", {}, raise_on_error=False)
        return not res.is_error and "pong" in json.dumps(res.data or res.content[0].text)
    except Exception:
        return False


async def call(client, name, args=None, expect_error=False):
    args = args or {}
    try:
        res = await client.call_tool(name, args, raise_on_error=False)
        is_error = res.is_error
        text = res.content[0].text if res.content else ""
    except Exception as e:  # transport failure
        is_error, text = True, repr(e)
    ok = (not is_error) != expect_error
    RESULTS.append((name, ok, args, text[:300].replace("\n", " ")))
    flag = "PASS" if ok else "FAIL"
    print(f"[{flag}] {name} {json.dumps(args)[:110]} -> {text[:160]!r}".replace("\n", " "), flush=True)
    if not await alive(client):
        print(f"!!! MuseScore stopped answering after {name}", flush=True)
        raise Crashed(name)
    return text


async def g_read(c):
    for name, args in [
        ("ping_musescore", {}),
        ("connect_to_musescore", {}),
        ("get_musescore_capabilities", {}),
        ("get_score", {}),
        ("get_score", {"format": "json", "end_measure": 2}),
        ("get_cursor_info", {}),
        ("list_parts", {}),
        ("get_staff_metadata", {"staff": 0}),
        ("get_style", {"keys": ["createMultiMeasureRests", "pageWidth"]}),
        ("get_layout", {}),
        ("get_key_signature", {}),
        ("get_score_path", {}),
        ("find_elements", {}),
    ]:
        await call(c, name, args, expect_error=name.startswith("get_playback"))


async def g_notes(c):
    await call(c, "go_to_beginning_of_score")
    await call(c, "add_note", {"pitch": 60, "duration": Q})
    await call(c, "add_note", {"pitch": 64, "duration": Q})
    await call(c, "add_note", {"pitch": 67, "duration": Q})
    await call(c, "go_to_measure", {"measure": 1})
    await call(c, "add_note", {"pitch": 60, "duration": Q, "advance_cursor_after_action": False})
    await call(c, "add_note", {"pitch": 64, "duration": Q, "add_to_chord": True, "advance_cursor_after_action": True})
    await call(c, "add_rest", {"duration": Q})
    await call(c, "add_note", {"pitch": 72, "duration": Q})
    # Ties need two notes of the same pitch in a row; the cursor must sit on the first
    await call(c, "go_to_measure", {"measure": 2})
    await call(c, "add_note", {"pitch": 62, "duration": {"numerator": 1, "denominator": 2}})
    await call(c, "go_to_measure", {"measure": 2})
    await call(c, "add_tied_note", {"duration": {"numerator": 1, "denominator": 2}})
    await call(c, "go_to_measure", {"measure": 3})
    await call(c, "add_tuplet", {"duration": Q, "ratio": {"numerator": 3, "denominator": 2}})
    for p in (60, 62, 64):
        await call(c, "add_note", {"pitch": p, "duration": E})
    await call(c, "go_to_measure", {"measure": 4})
    await call(c, "add_note", {"pitch": 65, "duration": Q, "voice": 1})
    await call(c, "go_to_measure", {"measure": 5})
    await call(c, "add_note", {"pitch": 60, "duration": Q})
    await call(c, "add_note", {"pitch": 60, "duration": Q})
    await call(c, "add_note", {"pitch": 62, "duration": Q})
    await call(c, "go_to_measure", {"measure": 5})
    await call(c, "add_lyrics", {"lyrics": ["Hel-", "lo", "_"]})
    await call(c, "go_to_measure", {"measure": 5})
    await call(c, "add_tie", {})
    await call(c, "go_to_measure", {"measure": 5})
    await call(c, "edit_note", {"pitch": 61})
    await call(c, "go_to_measure", {"measure": 5})
    await call(c, "transpose_selected_notes", {"semitones": 2})
    await call(c, "next_element")
    await call(c, "prev_element")
    await call(c, "next_staff")
    await call(c, "prev_staff")
    await call(c, "select_current_measure")
    await call(c, "select_custom_range", {"start_tick": 0, "end_tick": 1920, "start_staff": 0, "end_staff": 1})
    await call(c, "go_to_final_measure")
    await call(c, "append_measure", {"count": 2})
    await call(c, "go_to_measure", {"measure": 6})
    await call(c, "insert_measure")
    await call(c, "delete_measures", {"start_measure": 6, "end_measure": 6})
    await call(c, "go_to_measure", {"measure": 7})
    await call(c, "delete_selection")
    await call(c, "undo")
    await call(c, "get_score", {"end_measure": 8})


async def g_notation(c):
    await call(c, "go_to_measure", {"measure": 1})
    await call(c, "add_dynamic", {"dynamic": "mf"})
    await call(c, "add_dynamic", {"dynamic": "ff"})
    await call(c, "select_custom_range", {"start_tick": 0, "end_tick": 960, "start_staff": 0, "end_staff": 1})
    await call(c, "add_hairpin", {"hairpin": "crescendo"})
    await call(c, "select_custom_range", {"start_tick": 960, "end_tick": 1920, "start_staff": 0, "end_staff": 1})
    await call(c, "add_hairpin", {"hairpin": "diminuendo"})
    await call(c, "find_elements", {"kinds": ["hairpins", "dynamics"]})
    await call(c, "go_to_measure", {"measure": 2})
    await call(c, "set_clef", {"clef": "bass"})
    await call(c, "set_clef", {"clef": "treble"})
    await call(c, "go_to_measure", {"measure": 3})
    await call(c, "set_key_signature", {"fifths": 2, "mode": "major"})
    await call(c, "get_key_signature", {"measure": 3})
    await call(c, "add_articulation", {"start_measure": 1, "end_measure": 1, "symbol": "staccato"})
    await call(c, "add_articulation", {"start_measure": 1, "end_measure": 1, "symbol": "accent"})
    await call(c, "remove_articulations", {"start_measure": 1, "end_measure": 1, "symbols": ["staccato", "accent"]})
    await call(c, "go_to_measure", {"measure": 5})
    await call(c, "go_to_measure", {"measure": 5})
    await call(c, "add_tremolo", {"slashes": 2})
    await call(c, "get_score", {"start_measure": 1, "end_measure": 6})


async def g_structure(c):
    await call(c, "set_time_signature", {"numerator": 3, "denominator": 4})
    await call(c, "go_to_measure", {"measure": 1})
    await call(c, "set_tempo", {"bpm": 96})
    await call(c, "set_tempo", {"bpm": 120, "measure": 3})
    await call(c, "add_rehearsal_mark", {"measure": 1, "text": "A"})
    await call(c, "set_chord_symbol", {"measure": 1, "chord": "C"})
    await call(c, "set_chord_symbol", {"measure": 2, "chord": "G7"})
    await call(c, "move_chord_symbol", {"measure": 2, "to_measure": 3})
    await call(c, "add_marker", {"measure": 1, "marker": "segno"})
    await call(c, "add_marker", {"measure": 4, "marker": "fine"})
    await call(c, "add_break", {"measure": 4, "kind": "line"})
    await call(c, "set_repeat_barlines", {"start_measure": 1, "end_measure": 2})
    await call(c, "add_volta", {"start_measure": 3, "end_measure": 3, "endings": [1]})
    await call(c, "set_measures_per_system", {"per_system": 4})
    await call(c, "set_measures_per_system", {"per_system": 0})
    await call(c, "set_measure_stretch", {"stretch": 1.2, "start_measure": 1})
    await call(c, "set_measure_number", {"measure": 2, "add_to_number": 0})
    await call(c, "number_bars_as_played", {})
    await call(c, "number_bars_as_played", {"reset": True})
    await call(c, "find_repeated_measures", {})
    await call(c, "song_structure", {}, expect_error=None)
    await call(c, "find_groove_sections", {})
    await call(c, "ghost_notes", {})
    await call(c, "beam_over_rests", {})
    await call(c, "prepare_measure_repeat", {"start_measure": 2})
    await call(c, "label_section_counts", {"counts": [{"measure": 1, "text": "2x4"}]})


async def g_format(c):
    await call(c, "add_text", {"measure": 1, "text": "dolce"})
    await call(c, "add_text", {"measure": 1, "text": "cresc.", "kind": "expression", "placement": "below"})
    await call(c, "add_label", {"measure": 2, "text": "Verse"})
    await call(c, "find_elements", {"kinds": ["texts", "labels", "rehearsal_marks"]})
    await call(c, "set_properties", {"kinds": ["texts"], "placement": "below"})
    await call(c, "color_range", {"start_measure": 1, "end_measure": 2})
    await call(c, "clear_color", {"start_measure": 1, "end_measure": 2})
    await call(c, "highlight_bars", {"start_measure": 1, "end_measure": 2})
    await call(c, "highlight_notes", {"start_measure": 1, "end_measure": 2})
    await call(c, "highlight_symbols", {"start_measure": 1})
    await call(c, "highlight_markings", {"start_measure": 1})
    await call(c, "clear_highlights", {"start_measure": 1})
    await call(c, "remove_annotations", {"kinds": ["texts", "labels", "rehearsal_marks", "markers", "voltas", "chord_symbols", "breaks"]})
    await call(c, "set_style", {"styles": {"createMultiMeasureRests": False}})
    await call(c, "get_style", {"keys": ["createMultiMeasureRests"]})
    await call(c, "set_layout", {"styles": {"staffDistance": 6.5}})
    await call(c, "get_layout", {"keys": ["staffDistance"]})
    await call(c, "render", {"page": 1})
    await call(c, "render", {"measures": "1-2"})


async def g_staff(c):
    await call(c, "set_staff_mute", {"staff": 1, "mute": True})
    await call(c, "set_staff_mute", {"staff": 1, "mute": False})
    await call(c, "set_staff_visibility", {"staff": 1, "visible": False})
    await call(c, "set_staff_visibility", {"staff": 1, "visible": True})
    await call(c, "set_instrument_sound", {"staff": 0, "instrument_id": "piano"})
    await call(c, "add_instrument", {"instrument_id": "flute"})
    await call(c, "list_parts")
    await call(c, "get_staff_metadata", {"staff": 2})


async def g_playback(c):
    await call(c, "play_score")
    await asyncio.sleep(1)
    await call(c, "stop_playback")
    await call(c, "rewind_playback")


async def g_file(c):
    tmp = Path(tempfile.mkdtemp(prefix="mcp-audit-"))
    target = tmp / "audit-save.mscz"
    for ext, fmt in [("pdf", "pdf"), ("mxl", "mxl"), ("musicxml", "musicxml"), ("svg", "svg"), ("png", "png")]:
        await call(c, "export_score", {"path": str(tmp / f"audit.{ext}"), "format": fmt, "overwrite": True})
    await call(c, "get_score_path")
    await call(c, "save_score", {"score_path": str(target)})  # new score: MusicXML -> mscz, reopened
    await call(c, "get_score_path")
    await call(c, "go_to_measure", {"measure": 1})
    await call(c, "add_note", {"pitch": 71, "duration": Q})
    await call(c, "save_score", {"score_path": str(target)})  # bound: silent save
    await call(c, "save_score", {"score_path": str(tmp / "audit-copy.mscz")})  # save as a copy
    await call(c, "save_score", {"score_path": str(target.with_suffix(".txt"))}, expect_error=True)
    await call(c, "set_score_header", {"title": "Audit", "composer": "MCP"})
    await call(c, "set_end_notes", {"lines": ["audit"]})
    await call(c, "restore_backup", {})
    await call(c, "open_score", {"path": str(tmp / "audit-copy.mscz")})
    print(f"files in {tmp}", flush=True)


async def g_risky(c):
    await call(c, "go_to_measure", {"measure": 1})
    await call(c, "add_tremolo", {"slashes": 2})


GROUPS = dict(read=g_read, notes=g_notes, notation=g_notation, structure=g_structure,
              format=g_format, staff=g_staff, playback=g_playback, file=g_file, risky=g_risky)


async def main(names):
    async with Client(server.mcp) as c:
        try:
            for n in names:
                print(f"\n=== {n} ===", flush=True)
                await GROUPS[n](c)
        except Crashed as e:
            print(f"\nSTOPPED: MuseScore stopped after {e}")
        fails = [r for r in RESULTS if not r[1]]
        print(f"\n{len(RESULTS) - len(fails)}/{len(RESULTS)} passed; failures:")
        for name, _, args, text in fails:
            print(f"  {name} {json.dumps(args)[:90]}: {text[:200]}")


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1:] or [g for g in GROUPS if g != "risky"]))

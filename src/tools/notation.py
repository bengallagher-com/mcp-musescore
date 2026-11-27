"""Core notation editing tools for MuseScore MCP."""

from typing import Annotated, Literal, Optional

from fastmcp import FastMCP

from ..bars import BAR_HELP, Bar, bar_numbers, send
from ..client import MuseScoreClient


def setup_notation_tools(mcp: FastMCP, client: MuseScoreClient) -> None:
    """Register the first batch of notation editing tools."""

    @mcp.tool(
        description="Add a dynamic marking at the current cursor position, such as p, mf, or ff.",
        tags={"notation"},
    )
    async def add_dynamic(dynamic: Annotated[str, "Dynamic text, e.g. 'p', 'mf', or 'ff'"]):
        return await client.request("addDynamic", {"dynamic": dynamic})

    @mcp.tool(
        description="Add a crescendo or diminuendo hairpin across the current selection.",
        tags={"notation"},
    )
    async def add_hairpin(
        hairpin: Annotated[str, "Hairpin type: crescendo or diminuendo"]
    ):
        return await client.request("addHairpin", {"hairpin": hairpin})

    @mcp.tool(
        description="Add a visible clef change at the current cursor position.",
        tags={"notation"},
    )
    async def set_clef(
        clef: Annotated[
            Literal[
                "treble",
                "treble_8vb",
                "treble_8va",
                "bass",
                "bass_8vb",
                "bass_8va",
                "alto",
                "tenor",
                "soprano",
                "mezzo_soprano",
                "baritone",
                "percussion",
                "tab",
            ],
            "Clef name",
        ]
    ):
        return await client.request("setClef", {"clef": clef})

    @mcp.tool(
        description="Add a key signature at the current cursor position.",
        tags={"notation"},
    )
    async def set_key_signature(
        fifths: Annotated[int, "Number of sharps (positive) or flats (negative), from -7 to 7"],
        mode: Annotated[str, "Key mode: major or minor"] = "major",
    ):
        return await client.request("setKeySignature", {"fifths": fifths, "mode": mode})

    @mcp.tool(
        description="Read the effective key signature at a bar or at the current cursor, including fifths and mode.",
        tags={"notation", "score"},
        annotations={"readOnlyHint": True},
    )
    async def get_key_signature(measure: Annotated[Optional[Bar], f"Bar, {BAR_HELP}; omitted reads the cursor"] = None):
        if measure is None:
            return await client.request("getKeySignature", {})
        bars = await bar_numbers(client)
        return await send(client, bars, "getKeySignature", {"measure": bars.position(measure)})

    @mcp.tool(
        description="Add a single-chord tremolo to the selected chord. slashes is 1 to 4.",
        tags={"notation"},
    )
    async def add_tremolo(
        slashes: Annotated[int, "Number of tremolo slashes (1-4)"],
        kind: Annotated[Literal["single", "double", "triple", "fingered", "unmeasured"], "Tremolo kind"] = "single",
    ):
        return await client.request("addTremolo", {"slashes": slashes, "kind": kind})

    @mcp.tool(
        description="Add a grace note (acciaccatura, appoggiatura, etc.) to the chord at the cursor.",
        tags={"notation"},
    )
    async def add_grace_note(
        pitch: Annotated[Optional[int], "MIDI pitch for the grace note (0-127)"] = None,
        kind: Annotated[
            Literal[
                "acciaccatura",
                "appoggiatura",
                "grace4",
                "grace16",
                "grace32",
                "grace8_after",
                "grace16_after",
                "grace32_after",
            ],
            "Grace note kind",
        ] = "acciaccatura",
        slash: Annotated[bool, "True for acciaccatura (slashed), False for appoggiatura (when kind is default)"] = True,
    ):
        params: dict = {"kind": kind, "slash": slash}
        if pitch is not None:
            params["pitch"] = pitch
        return await client.request("addGraceNote", params)

    @mcp.tool(
        description="Mark or unmark the selected note(s) as ghost notes (parenthesized noteheads).",
        tags={"notation"},
    )
    async def set_ghost_note(
        ghost: Annotated[bool, "True to mark as ghost note, False to clear"] = True,
    ):
        return await client.request("setGhostNote", {"ghost": ghost})

    @mcp.tool(
        description="Respell selected notes enharmonically (auto, sharps, or flats).",
        tags={"notation"},
    )
    async def respell_notes(
        mode: Annotated[Literal["auto", "sharps", "flats"], "Respell mode"] = "auto",
    ):
        return await client.request("respellNotes", {"mode": mode})

    @mcp.tool(
        description="Edit the pitch and/or duration of the single selected note or chord.",
        tags={"notation"},
    )
    async def edit_note(
        pitch: Annotated[Optional[int], "New MIDI pitch for a single-note chord (0-127)"] = None,
        duration: Annotated[Optional[dict], "New duration as {numerator, denominator}"] = None,
    ):
        params = {}
        if pitch is not None:
            params["pitch"] = pitch
        if duration is not None:
            params["duration"] = duration
        return await client.request("editNote", params)

    @mcp.tool(
        description="Transpose every selected note by a chromatic semitone offset.",
        tags={"notation"},
    )
    async def transpose_selected_notes(
        semitones: Annotated[int, "Chromatic interval in semitones, from -127 to 127"]
    ):
        return await client.request("transposeSelectedNotes", {"semitones": semitones})

    @mcp.tool(
        description="Add a slur over a range of measures or staves (or over the current selection when start_measure is omitted).",
        tags={"notation"},
    )
    async def add_slur(
        start_measure: Annotated[Optional[Bar], f"First bar, {BAR_HELP}."] = None,
        end_measure: Annotated[Optional[Bar], "Last bar (inclusive)."] = None,
        first_staff: Annotated[int, "First staff (0-based)."] = 0,
        last_staff: Annotated[Optional[int], "Last staff (0-based, inclusive)."] = None,
    ):
        if start_measure is None and end_measure is None:
            return await client.request("addSlur", {})
        bars = await bar_numbers(client)
        first, last = bars.bounds(start_measure or 1, end_measure)
        params = {
            "startMeasure": first,
            "endMeasure": last,
            "startStaff": first_staff,
            "endStaff": (last_staff if last_staff is not None else first_staff) + 1,
        }
        return await send(client, bars, "addSlur", params)

    @mcp.tool(
        description="Add an ornament (trill, mordent, turn, etc.) at the cursor.",
        tags={"notation"},
    )
    async def add_ornament(
        ornament: Annotated[str, "Ornament name: trill, short_trill, long_trill, mordent, inverted_mordent, upper_mordent, lower_mordent, turn, inverted_turn, turn_slash, shake, haydn, tremblement"]
    ):
        return await client.request("addOrnament", {"ornament": ornament})

    @mcp.tool(
        description="Set the note head type of the selected note(s).",
        tags={"notation"},
    )
    async def set_note_head_type(
        head_type: Annotated[str, "Note head type: normal, cross, x, plus, xcircle, withx, triangle, triangle_up, triangle_down, diamond, large_diamond, slash, slashed1, slashed2, square, circle, heavy_x, rectangle, sol, la, fa, mi, do, re, ti"]
    ):
        return await client.request("setNoteHeadType", {"headType": head_type})

    @mcp.tool(
        description="Set the barline type at the end of a measure (normal, double, final, start_repeat, end_repeat, end_start_repeat, dashed, dotted, heavy, double_heavy, reverse_end).",
        tags={"notation", "structure"},
    )
    async def set_barline(
        measure: Annotated[Bar, f"Bar, {BAR_HELP}"],
        barline_type: Annotated[str, "Barline type: normal, double, final, start_repeat, end_repeat, end_start_repeat, dashed, dotted, heavy, double_heavy, reverse_end"]
    ):
        bars = await bar_numbers(client)
        return await send(client, bars, "setBarline", {"measure": bars.position(measure), "barlineType": barline_type})

    @mcp.tool(
        description="Add a pedal marking (sustain, sostenuto, una_corda) at the cursor or over a measure range.",
        tags={"notation"},
    )
    async def add_pedal(
        pedal_type: Annotated[str, "Pedal type: sustain, sostenuto, una_corda (default sustain)"] = "sustain",
        start_measure: Annotated[Optional[Bar], f"First bar, {BAR_HELP} (optional; defaults to selection)"] = None,
        end_measure: Annotated[Optional[Bar], "Last bar (inclusive)."] = None,
        staff: Annotated[int, "Staff (0-based)"] = 0,
    ):
        params: dict = {"pedalType": pedal_type, "staff": staff}
        if start_measure is None:
            return await client.request("addPedal", params)
        bars = await bar_numbers(client)
        first, last = bars.bounds(start_measure, end_measure)
        params["startMeasure"] = first
        params["endMeasure"] = last
        return await send(client, bars, "addPedal", params)

    @mcp.tool(
        description="Add an ottava line (8va, 8vb, 15ma, 15mb, 22ma, 22mb) at the cursor or over a measure range.",
        tags={"notation"},
    )
    async def add_ottava(
        ottava: Annotated[str, "Ottava: 8va, 8vb, 15ma, 15mb, 22ma, or 22mb"],
        start_measure: Annotated[Optional[Bar], f"First bar, {BAR_HELP} (optional; defaults to selection)"] = None,
        end_measure: Annotated[Optional[Bar], "Last bar (inclusive)."] = None,
        staff: Annotated[int, "Staff (0-based)"] = 0,
    ):
        params: dict = {"ottava": ottava, "staff": staff}
        if start_measure is None:
            return await client.request("addOttava", params)
        bars = await bar_numbers(client)
        first, last = bars.bounds(start_measure, end_measure)
        params["startMeasure"] = first
        params["endMeasure"] = last
        return await send(client, bars, "addOttava", params)

    @mcp.tool(
        description="Add an arpeggio at the cursor chord (normal, up, down, bracket, up_straight, down_straight).",
        tags={"notation"},
    )
    async def add_arpeggio(
        kind: Annotated[str, "Arpeggio kind: normal, up, down, bracket, up_straight, down_straight (default up)"] = "up"
    ):
        return await client.request("addArpeggio", {"kind": kind})

    @mcp.tool(
        description="Add a fermata at the cursor (normal, short, long, very_long, above, below).",
        tags={"notation"},
    )
    async def add_fermata(
        kind: Annotated[str, "Fermata kind: normal, short, long, very_long, above, below (default normal)"] = "normal",
        placement: Annotated[Optional[Literal["above", "below"]], "Optional placement override: above or below"] = None,
    ):
        params: dict = {"kind": kind}
        if placement is not None:
            params["placement"] = placement
        return await client.request("addFermata", params)

    @mcp.tool(
        description="Add a gradual tempo change line (rit., accel., etc.) over a range of measures.",
        tags={"notation", "time"},
    )
    async def add_gradual_tempo_change(
        start_measure: Annotated[Bar, f"First bar, {BAR_HELP}"],
        end_measure: Annotated[Optional[Bar], "Last bar (inclusive). Defaults to start_measure."] = None,
        text: Annotated[str, "Tempo change text, e.g. 'rit.' or 'accel.'"] = "rit.",
        staff: Annotated[int, "Staff (0-based)"] = 0,
    ):
        bars = await bar_numbers(client)
        first, last = bars.bounds(start_measure, end_measure)
        return await send(
            client,
            bars,
            "addGradualTempoChange",
            {"startMeasure": first, "endMeasure": last, "text": text, "staff": staff},
        )

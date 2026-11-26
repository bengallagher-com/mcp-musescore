"""Core notation editing tools for MuseScore MCP."""

from typing import Annotated, List, Literal, Optional

from fastmcp import FastMCP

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
    async def set_clef(clef: Annotated[str, "Clef name: treble, bass, alto, tenor, or percussion"]):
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
    async def get_key_signature(measure: Annotated[Optional[int], "1-based bar; omitted reads the cursor"] = None):
        params = {} if measure is None else {"measure": measure}
        return await client.request("getKeySignature", params)

    @mcp.tool(
        description="Add an acciaccatura or appoggiatura grace note before the chord at the cursor.",
        tags={"notation", "notes"},
    )
    async def add_grace_note(
        pitch: Annotated[int, "MIDI pitch value (0-127)"],
        duration: Annotated[dict, 'Grace duration as {"numerator": int, "denominator": int}'] = {"numerator": 1, "denominator": 16},
        slash: Annotated[bool, "Use a slash for an acciaccatura"] = True,
        tpc: Annotated[Optional[int], "Optional MuseScore tonal pitch class spelling"] = None,
    ):
        params = {"pitch": pitch, "duration": duration, "slash": slash}
        if tpc is not None:
            params["tpc"] = tpc
        return await client.request("addGraceNote", params)

    @mcp.tool(
        description="Add a single-chord tremolo to the selected chord. slashes is 1, 2, or 3.",
        tags={"notation"},
    )
    async def add_tremolo(
        slashes: Annotated[int, "Number of tremolo slashes (1-3)"],
        kind: Annotated[Literal["single", "double", "triple", "fingered", "unmeasured"], "Tremolo kind"] = "single",
    ):
        return await client.request("addTremolo", {"slashes": slashes, "kind": kind})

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

"""Staff and instrument tools for MuseScore MCP."""

from typing import Annotated

from fastmcp import FastMCP

from ..client import MuseScoreClient


def setup_staff_instruments_tools(
    mcp: FastMCP, client: MuseScoreClient
) -> None:
    """Register the staff and instrument tools.

    Args:
        mcp (FastMCP): The server to register the tools on.
        client (MuseScoreClient): The client the tools send their commands
            through.
    """

    @mcp.tool(
        description="Add a new staff/instrument to the score.",
        tags={"staff"},
    )
    async def add_instrument(
        instrument_id: Annotated[str, "ID of the instrument to add"],
    ):
        return await client.request(
            "addInstrument", {"instrumentId": instrument_id}
        )

    @mcp.tool(
        description="Mute or unmute a staff.",
        tags={"staff"},
    )
    async def set_staff_mute(
        staff: Annotated[int, "Staff number (0-based)"],
        mute: Annotated[bool, "True to mute, False to unmute"],
    ):
        return await client.request(
            "setStaffMute", {"staff": staff, "mute": mute}
        )

    @mcp.tool(
        description="Change the sound of an instrument on a staff.",
        tags={"staff"},
    )
    async def set_instrument_sound(
        staff: Annotated[int, "Staff number (0-based)"],
        instrument_id: Annotated[str, "ID of the new instrument sound"],
    ):
        return await client.request(
            "setInstrumentSound",
            {"staff": staff, "instrumentId": instrument_id},
        )

    @mcp.tool(
        description="Read the metadata MuseScore exposes for one staff, including part name, short name, instrument ID, drum status, and visibility.",
        tags={"staff", "metadata"},
    )
    async def get_staff_metadata(
        staff: Annotated[int, "Staff number (0-based)"],
    ):
        return await client.request("getStaffMetadata", {"staff": staff})

    @mcp.tool(
        description="Show or hide one staff in the score. This changes notation visibility only and does not mute playback.",
        tags={"staff", "layout"},
    )
    async def set_staff_visibility(
        staff: Annotated[int, "Staff number (0-based)"],
        visible: Annotated[bool, "True to show, False to hide"],
    ):
        return await client.request(
            "setStaffVisibility", {"staff": staff, "visible": visible}
        )

    @mcp.tool(
        description="List the parts in the open score with their staff ranges, names, instrument IDs, and drum status.",
        tags={"staff", "metadata"},
    )
    async def list_parts():
        return await client.request("listParts")

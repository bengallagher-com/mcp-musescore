"""Playback transport tools for MuseScore."""

from fastmcp import FastMCP

from ..client import MuseScoreClient


def setup_playback_tools(mcp: FastMCP, client: MuseScoreClient) -> None:
    """Register the MuseScore playback transport tools."""

    @mcp.tool(
        description=(
            "Start MuseScore playback from its current playback position. "
            "MuseScore confirms that the transport action was dispatched, but "
            "the plugin API cannot report whether audio is actually sounding."
        ),
        tags={"playback"},
    )
    async def play_score():
        return await client.request("playbackPlay")

    @mcp.tool(
        description=(
            "Stop MuseScore playback. The plugin API confirms dispatch of the "
            "transport action, but does not expose a readable playback state."
        ),
        tags={"playback"},
    )
    async def stop_playback():
        return await client.request("playbackStop")

    @mcp.tool(
        description=(
            "Rewind MuseScore playback to the beginning of the score. Arbitrary "
            "seeking is not exposed by the MuseScore 4.7 plugin API."
        ),
        tags={"playback"},
    )
    async def rewind_playback():
        return await client.request("playbackRewind")

    @mcp.tool(
        description=(
            "Read playback status. Unsupported: MuseScore 4.7's plugin API does "
            "not expose whether audio is playing or stopped."
        ),
        tags={"playback"},
    )
    async def get_playback_status():
        return await client.request("getPlaybackStatus")

    @mcp.tool(
        description=(
            "Read the playback position. Unsupported: MuseScore 4.7's plugin "
            "API does not expose the playback caret or its position."
        ),
        tags={"playback"},
    )
    async def get_playback_position():
        return await client.request("getPlaybackPosition")

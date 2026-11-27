"""Playback MCP wrappers against the in-memory plugin mock."""

from test_integration import run_with_mock


def test_playback_transport_actions_are_forwarded_and_report_dispatch():
    async def scenario(client, mock):
        for tool, action in (
            ("play_score", "playbackPlay"),
            ("stop_playback", "playbackStop"),
            ("rewind_playback", "playbackRewind"),
        ):
            result = await client.call_tool(tool, {})
            assert result.data["verified"] == "dispatched"
            assert mock.commands[-1] == {"action": action, "params": {}}

    run_with_mock(scenario)


def test_playback_status_and_position_are_not_registered():
    async def scenario(client, mock):
        tools = {tool.name for tool in await client.list_tools()}
        assert "get_playback_status" not in tools
        assert "get_playback_position" not in tools

    run_with_mock(scenario)

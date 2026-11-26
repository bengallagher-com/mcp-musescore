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


def test_playback_status_and_position_are_explicitly_unsupported():
    async def scenario(client, mock):
        status = await client.call_tool(
            "get_playback_status", {}, raise_on_error=False
        )
        position = await client.call_tool(
            "get_playback_position", {}, raise_on_error=False
        )
        assert status.is_error
        assert position.is_error
        assert "playback status" in str(status.content[0].text)
        assert "playback position" in str(position.content[0].text)

    run_with_mock(scenario)

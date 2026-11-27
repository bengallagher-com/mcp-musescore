"""Checks against the step types, the one list of the plugin's actions."""

import asyncio
import re
from pathlib import Path

import pytest
from fastmcp import Client
from mock_musescore import MockMuseScore, MockScore

import server
from src.types import SEQUENCE_STEPS

ROOT = Path(__file__).resolve().parent.parent
PLUGIN = (ROOT / "musescore-mcp-websocket.qml").read_text(encoding="utf-8")


def test_plugin_has_visible_server_status_and_restart_path():
    # MuseScore scans legacy plugin metadata only up to the first nested block.
    metadata = PLUGIN.split("MuseScore {", 1)[1].split("{", 1)[0]
    assert 'pluginType: "dialog"' in metadata
    assert "implicitWidth:" in metadata
    assert "implicitHeight:" in metadata
    assert 'property string serverState: "Stopped"' in PLUGIN
    assert 'text: "Restart Server"' in PLUGIN
    assert "function restartServer()" in PLUGIN
    assert "function websocketServerAvailable()" in PLUGIN
    assert "bindWebsocketServer();" in PLUGIN
    assert "onClicked: root.quit()" in PLUGIN

MOCK_GAPS = {
    "addTuplet",
    "deleteSelection",
    "insertMeasure",
    "nextElement",
    "prevElement",
    "nextStaff",
    "prevStaff",
    "selectCurrentMeasure",
    "selectCustomRange",
    "syncStateToSelection",
    "saveScoreAs",
    "getScorePath",
}
"""Plugin commands the mock does not implement yet. Tests of them run against
the real plugin only.
"""


def plugin_sequence_actions():
    block = re.search(r"var validCommands = \[(.*?)\];", PLUGIN, re.S)
    assert block, "validCommands not found in the plugin"
    return set(re.findall(r'"(\w+)"', block.group(1)))


def plugin_commands():
    body = re.search(
        r"function processCommand\(command\) \{(.*?)default:", PLUGIN, re.S
    )
    assert body, "processCommand not found in the plugin"
    return set(re.findall(r'case "(\w+)":', body.group(1)))


def mock_commands():
    return {
        name.removeprefix("_do_")
        for name in dir(MockMuseScore)
        if name.startswith("_do_")
    }


def test_the_plugin_runs_exactly_the_registered_steps():
    # processSequence may nest in the plugin; the step types don't offer it
    assert plugin_sequence_actions() - {"processSequence"} == set(
        SEQUENCE_STEPS
    )


def test_every_registered_step_is_a_plugin_command():
    assert set(SEQUENCE_STEPS) <= plugin_commands()


def test_capabilities_is_a_plugin_command_but_not_a_sequence_step():
    assert "getCapabilities" in plugin_commands()
    assert "getCapabilities" not in SEQUENCE_STEPS


def test_the_mock_implements_every_plugin_command_but_the_known_gaps():
    plugin, mock = plugin_commands(), mock_commands()
    assert mock <= plugin, f"the plugin has no {sorted(mock - plugin)}"
    assert plugin - mock == MOCK_GAPS, (
        "update MOCK_GAPS: "
        f"newly missing {sorted(plugin - mock - MOCK_GAPS)}, "
        f"now implemented {sorted(MOCK_GAPS - (plugin - mock))}"
    )


def test_the_mock_refuses_a_parameter_no_step_type_names():
    mock = MockMuseScore(MockScore(measures=2))
    reply = mock.handle_message(
        '{"action": "goToMeasure", "params": {"measure": 1, "bar": 2}}'
    )
    assert reply["status"] == "error"
    assert "bar" in reply["message"]


def documented_tools(path):
    """Return tool names in either Markdown reference format."""
    text = (ROOT / path).read_text(encoding="utf-8")
    return set(re.findall(r"(?:^\||^- ) `([A-Za-z][A-Za-z0-9_]*)`", text, re.M))


def documented_sequence_actions():
    text = (ROOT / "skills/mcp-musescore/references/tools.md").read_text(
        encoding="utf-8"
    )
    block = re.search(
        r"The currently accepted inner actions are:\s*```text\s*(.*?)```",
        text,
        re.S,
    )
    assert block, "sequence action list not found in the skill reference"
    return set(re.findall(r"\b[A-Za-z][A-Za-z0-9]+\b", block.group(1)))


def test_skill_documents_exactly_the_sequence_actions():
    assert documented_sequence_actions() == set(SEQUENCE_STEPS) | {
        "processSequence"
    }


def test_tool_references_have_exactly_the_registered_tools():
    async def names():
        async with Client(server.mcp) as client:
            return {tool.name for tool in await client.list_tools()}

    registered = asyncio.run(names())
    for path in ("docs/tools.md", "skills/mcp-musescore/references/tools.md"):
        assert documented_tools(path) == registered, path


def test_skill_tool_count_matches_the_registered_tools():
    text = (ROOT / "skills/mcp-musescore/references/tools.md").read_text(
        encoding="utf-8"
    )
    declared = re.search(r"currently registers (\d+) public tools", text)
    assert declared, "public tool count not found in the skill reference"

    async def count():
        async with Client(server.mcp) as client:
            return len(await client.list_tools())

    assert int(declared.group(1)) == asyncio.run(count())


def test_mock_supported_public_wrappers_are_exercised():
    """Keep the mock-backed integration suite from silently losing coverage."""
    async def names():
        async with Client(server.mcp) as client:
            return {tool.name for tool in await client.list_tools()}

    registered = asyncio.run(names())
    mock_actions = mock_commands()
    public = {
        name
        for name in registered
        if name != "processSequence"
        and "_" in name
        and (camel := name.split("_"))
        and (camel[0] + "".join(part.title() for part in camel[1:]))
        in mock_actions
    }
    integration = (ROOT / "tests/test_integration.py").read_text(
        encoding="utf-8"
    )
    playback = (ROOT / "tests/test_playback.py").read_text(encoding="utf-8")
    integration += playback
    covered = {
        match.group(1)
        for match in re.finditer(
            r'call_tool\(\s*["\']([a-z][a-z0-9_]*)', integration
        )
    }
    assert public <= covered, (
        "uncovered mock-backed wrappers: "
        f"{sorted(public - covered)}"
    )


@pytest.mark.parametrize(
    "docs",
    [
        ("docs/tools.md", "docs/drum-charts.md"),
        ("skills/mcp-musescore/references/tools.md",),
    ],
)
def test_every_tool_is_documented(docs):
    async def names():
        async with Client(server.mcp) as client:
            return [t.name for t in await client.list_tools()]

    doc = " and ".join(docs)
    text = "".join((ROOT / d).read_text(encoding="utf-8") for d in docs)
    missing = [
        n for n in asyncio.run(names()) if not re.search(rf"`{n}[`(]", text)
    ]
    assert not missing, f"{doc} does not mention {missing}"

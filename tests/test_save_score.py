"""Tests for save_score, get_score_path and the file lookup behind the file tools.

The plugin API cannot tell whether a score has a file, and its Save command
opens a modal dialog for a score without one. These tests run the tools against
the mock plugin, which counts such blocked saves, and never start MuseScore:
the command line converter is replaced by a fake that writes a real .mscz.
"""

import json
import os
import shutil
import subprocess
import zipfile
from pathlib import Path

import pytest
from fastmcp.exceptions import ToolError
from mock_musescore import MockScore
from test_integration import run_with_mock

from src.mscz import cli
from src.mscz.locate import (
    find_files_with_score_id,
    read_score_id,
    score_shape,
    write_score_id,
)
from src.tools import score_file

JAZZ = (
    Path(__file__).resolve().parent.parent
    / "examples"
    / "jazz piano"
    / "Jazz Piano.mscz"
)
"""A real score with 2 staves and 8 bars."""


@pytest.fixture(autouse=True)
def isolated(tmp_path, monkeypatch):
    """Keep the tests away from MuseScore's own folders and the real CLI."""
    monkeypatch.setenv("MCP_MUSESCORE_BACKUP_DIR", str(tmp_path / "backups"))
    monkeypatch.setenv("MUSESCORE_DATA_DIR", str(tmp_path / "no-musescore"))
    monkeypatch.setenv("MUSESCORE_BIN", "none")
    score_file.KNOWN_PATHS.clear()
    score_file.PART_SOURCES.clear()
    yield
    score_file.KNOWN_PATHS.clear()
    score_file.PART_SOURCES.clear()


def id_in_mxl(path: Path) -> str:
    """Read the score ID the mock wrote into its MusicXML export."""
    with zipfile.ZipFile(path) as z:
        xml = z.read("score.xml").decode()
    marker = 'name="mcpScoreId">'
    return xml.split(marker)[1].split("<")[0]


def fake_converter(monkeypatch, carry_id=True, source=JAZZ, calls=None):
    """Replace MuseScore's converter by one that writes a real tiny .mscz.

    Args:
        monkeypatch: pytest's monkeypatch.
        carry_id (bool): Whether the converted file holds the score ID from the
            MusicXML, as MuseScore's import does.
        source (Path): The score file the "conversion" produces.
        calls (list): Receives (src, dst) of each conversion.
    """

    def convert(src, dst, timeout=120):
        src, dst = Path(src), Path(dst)
        assert zipfile.is_zipfile(src), "the export must be a MusicXML archive"
        if calls is not None:
            calls.append((src, dst))
        shutil.copy(source, dst)
        if carry_id:
            write_score_id(dst, id_in_mxl(src))
        return dst

    monkeypatch.setattr(score_file, "convert_to_mscz", convert)


def bound_score(tmp_path, name="Bound.mscz", score_id="mcp-bound-1"):
    """A mock score saved in a file that carries its ID."""
    path = tmp_path / name
    shutil.copy(JAZZ, path)
    write_score_id(path, score_id)
    score = MockScore(staves=2, measures=8)
    score.file_path, score.score_id = str(path), score_id
    list_as_recent(tmp_path, path)
    return path, score


def list_as_recent(tmp_path, *paths):
    """List files in MuseScore's recent files, where the server looks them up."""
    data = tmp_path / "no-musescore"
    data.mkdir(exist_ok=True)
    (data / "recent_files.json").write_text(
        json.dumps([str(p) for p in paths])
    )


def actions_of(mock):
    return [command["action"] for command in mock.commands]


def call(c, tool, params, ok=True):
    return c.call_tool(tool, params, raise_on_error=ok)


# --- a new score: no file, so MusicXML export + CLI conversion + reopen ---


def test_a_new_score_is_created_through_musicxml_and_reopened(
    tmp_path, monkeypatch
):
    calls = []
    fake_converter(monkeypatch, calls=calls)
    target = tmp_path / "New Song.mscz"

    async def scenario(c, mock):
        result = (
            await c.call_tool("save_score", {"score_path": str(target)})
        ).data
        assert result["success"] is True
        assert result["operation"] == "create"
        assert result["fidelity"] == "musicxml-roundtrip"
        assert result["file"] == str(target)
        assert result["reopened"] is True
        assert any("MusicXML" in w for w in result["warnings"])
        assert target.is_file() and zipfile.is_zipfile(target)
        assert score_shape(target) == (2, 8)
        # The score is now bound to the new file, with its ID
        assert mock.opened == [str(target)]
        assert mock.score.file_path == str(target)
        assert read_score_id(target) == mock.score.score_id
        assert score_file.KNOWN_PATHS[mock.score.score_id] == target
        # A dialog-opening save was never attempted
        actions = actions_of(mock)
        assert "saveScore" not in actions and mock.blocked_saves == 0
        assert actions.index("ensureScoreId") < actions.index("exportScore")
        assert actions.index("exportScore") < actions.index("reopenScore")
        export = [c for c in mock.commands if c["action"] == "exportScore"]
        assert export[0]["params"]["path"].endswith(".mxl")
        # The temporary export is gone
        assert not Path(export[0]["params"]["path"]).exists()
        assert len(calls) == 1 and calls[0][1].suffix == ".mscz"

        # From now on the score is bound: saving is silent and lossless
        again = (
            await c.call_tool("save_score", {"score_path": str(target)})
        ).data
        assert again["operation"] == "save" and again["fidelity"] == "full"
        assert mock.save_calls == 1 and mock.blocked_saves == 0

        located = (await c.call_tool("get_score_path", {})).data
        assert located["path"] == str(target) and located["saved"] is True

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_the_id_is_written_into_the_converted_file_if_import_dropped_it(
    tmp_path, monkeypatch
):
    fake_converter(monkeypatch, carry_id=False)
    target = tmp_path / "No Id.mscz"

    async def scenario(c, mock):
        assert read_score_id(JAZZ) is None
        await c.call_tool("save_score", {"score_path": str(target)})
        assert read_score_id(target) == mock.score.score_id is not None

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_create_without_reopen_leaves_the_score_unbound(
    tmp_path, monkeypatch
):
    fake_converter(monkeypatch)
    target = tmp_path / "Unbound.mscz"

    async def scenario(c, mock):
        result = (
            await c.call_tool(
                "save_score", {"score_path": str(target), "reopen": False}
            )
        ).data
        assert result["operation"] == "create" and result["reopened"] is False
        assert target.is_file()
        assert "reopenScore" not in actions_of(mock) and mock.opened == []
        assert any("reopen=False" in w for w in result["warnings"])

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_a_failed_reopen_is_reported_not_raised(tmp_path, monkeypatch):
    fake_converter(monkeypatch)
    target = tmp_path / "Stuck.mscz"

    async def scenario(c, mock):
        mock.opens_in_new_window = True
        result = (
            await c.call_tool("save_score", {"score_path": str(target)})
        ).data
        assert target.is_file()
        assert result["reopened"] is False and "next_step" in result

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_a_converted_file_of_the_wrong_shape_is_refused(tmp_path, monkeypatch):
    fake_converter(monkeypatch)
    target = tmp_path / "Shape.mscz"

    async def scenario(c, mock):
        result = await call(
            c, "save_score", {"score_path": str(target)}, ok=False
        )
        assert result.is_error
        text = result.content[0].text
        assert "2 staves and 8 bars" in text and "nothing was written" in text
        assert not target.exists()
        assert "reopenScore" not in actions_of(mock)

    run_with_mock(scenario, MockScore(staves=3, measures=8))


def test_a_new_score_never_calls_the_plugins_save(tmp_path, monkeypatch):
    """The failure paths must not fall back to the Save dialog either."""

    def convert(src, dst, timeout=120):
        raise ToolError("converter failed")

    monkeypatch.setattr(score_file, "convert_to_mscz", convert)

    async def scenario(c, mock):
        result = await call(
            c,
            "save_score",
            {"score_path": str(tmp_path / "Fail.mscz")},
            ok=False,
        )
        assert result.is_error and "converter failed" in result.content[0].text
        assert "saveScore" not in actions_of(mock) and mock.blocked_saves == 0
        assert not (tmp_path / "Fail.mscz").exists()

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_a_new_score_does_not_replace_another_file_without_overwrite(
    tmp_path, monkeypatch
):
    fake_converter(monkeypatch)
    target = tmp_path / "Taken.mscz"
    target.write_text("someone else's file")

    async def scenario(c, mock):
        result = await call(
            c, "save_score", {"score_path": str(target)}, ok=False
        )
        assert result.is_error and "overwrite=True" in result.content[0].text
        assert target.read_text() == "someone else's file"
        assert "exportScore" not in actions_of(mock)

        done = (
            await c.call_tool(
                "save_score", {"score_path": str(target), "overwrite": True}
            )
        ).data
        assert done["operation"] == "create" and zipfile.is_zipfile(target)

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_the_missing_cli_error_says_what_to_do(tmp_path):
    """No converter fake here: MUSESCORE_BIN=none means no MuseScore."""
    target = tmp_path / "NoCli.mscz"

    async def scenario(c, mock):
        result = await call(
            c, "save_score", {"score_path": str(target)}, ok=False
        )
        text = result.content[0].text
        assert result.is_error
        assert "MUSESCORE_BIN" in text and "File > Save" in text
        assert not target.exists()
        assert "saveScore" not in actions_of(mock)

    run_with_mock(scenario, MockScore(staves=2, measures=8))


# --- a score bound to a file: silent save, copy for save-as ---


def test_a_bound_score_is_saved_silently_into_its_own_file(tmp_path):
    path, score = bound_score(tmp_path)

    async def scenario(c, mock):
        result = (
            await c.call_tool("save_score", {"score_path": str(path)})
        ).data
        assert result["operation"] == "save" and result["fidelity"] == "full"
        assert result["file"] == str(path)
        assert mock.save_calls == 1 and mock.blocked_saves == 0
        save = [c for c in mock.commands if c["action"] == "saveScore"]
        assert save[0]["params"] == {"fileKnown": True}
        assert "exportScore" not in actions_of(mock)
        assert "reopenScore" not in actions_of(mock)

    run_with_mock(scenario, score)


def test_a_bound_score_saved_elsewhere_is_copied_in_full(tmp_path):
    path, score = bound_score(tmp_path)
    copy = tmp_path / "Copy.mscz"

    async def scenario(c, mock):
        result = (
            await c.call_tool("save_score", {"score_path": str(copy)})
        ).data
        assert result["operation"] == "save_as"
        assert result["fidelity"] == "full"
        assert result["file"] == str(copy) and result["source"] == str(path)
        assert copy.read_bytes() == path.read_bytes()
        assert read_score_id(copy) == "mcp-bound-1"
        # The open score stays bound to the original file
        assert score_file.KNOWN_PATHS["mcp-bound-1"] == path
        assert mock.score.file_path == str(path) and mock.opened == []
        assert mock.save_calls == 1 and mock.blocked_saves == 0
        assert not list(tmp_path.glob(".*.tmp"))

    run_with_mock(scenario, score)


def test_save_as_refuses_to_replace_a_different_file(tmp_path):
    path, score = bound_score(tmp_path)
    other = tmp_path / "Other.mscz"
    other.write_bytes(b"not a score")

    async def scenario(c, mock):
        result = await call(
            c, "save_score", {"score_path": str(other)}, ok=False
        )
        assert result.is_error
        assert "already exists" in result.content[0].text
        assert "overwrite=True" in result.content[0].text
        assert other.read_bytes() == b"not a score"

        done = (
            await c.call_tool(
                "save_score", {"score_path": str(other), "overwrite": True}
            )
        ).data
        assert done["operation"] == "save_as"
        assert other.read_bytes() == path.read_bytes()

    run_with_mock(scenario, score)


def test_save_as_to_another_suffix_is_refused(tmp_path):
    path, score = bound_score(tmp_path)

    async def scenario(c, mock):
        result = await call(
            c,
            "save_score",
            {"score_path": str(tmp_path / "Other.mscx")},
            ok=False,
        )
        assert result.is_error and "same suffix" in result.content[0].text
        assert not (tmp_path / "Other.mscx").exists()

    run_with_mock(scenario, score)


def test_a_file_opened_from_disk_is_adopted_by_name_and_shape(tmp_path):
    """A score opened from a file has no ID in it until it is saved once."""
    path = tmp_path / "Jazz Piano.mscz"
    shutil.copy(JAZZ, path)
    score = MockScore(staves=2, measures=8)
    score.file_path, score.score_name = str(path), "Jazz Piano"

    async def scenario(c, mock):
        result = (
            await c.call_tool("save_score", {"score_path": str(path)})
        ).data
        assert result["operation"] == "save" and mock.blocked_saves == 0
        assert read_score_id(path) == mock.score.score_id

    run_with_mock(scenario, score)


def test_a_file_that_merely_exists_is_not_adopted(tmp_path, monkeypatch):
    """A same-named file of another shape must not receive a save."""
    path = tmp_path / "Other.mscz"
    shutil.copy(JAZZ, path)
    fake_converter(monkeypatch)
    score = MockScore(staves=3, measures=8)
    score.score_name = "Other"

    async def scenario(c, mock):
        result = await call(
            c, "save_score", {"score_path": str(path)}, ok=False
        )
        assert result.is_error  # new score: file taken, no overwrite
        assert "saveScore" not in actions_of(mock)
        assert mock.blocked_saves == 0

    run_with_mock(scenario, score)


# --- path validation ---


@pytest.mark.parametrize("name", ["score.pdf", "score", "score.mscz.bak"])
def test_save_score_needs_a_score_suffix(tmp_path, name):
    async def scenario(c, mock):
        result = await call(
            c, "save_score", {"score_path": str(tmp_path / name)}, ok=False
        )
        assert result.is_error and ".mscz or .mscx" in result.content[0].text
        assert mock.commands == []

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_save_score_needs_an_existing_folder(tmp_path):
    async def scenario(c, mock):
        target = tmp_path / "missing" / "Song.mscz"
        result = await call(
            c, "save_score", {"score_path": str(target)}, ok=False
        )
        assert result.is_error
        assert "does not exist" in result.content[0].text
        assert not target.parent.exists()
        assert mock.commands == []

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_save_score_refuses_a_folder_and_an_empty_path(tmp_path):
    (tmp_path / "Folder.mscz").mkdir()

    async def scenario(c, mock):
        for value in (str(tmp_path / "Folder.mscz"), "  "):
            result = await call(c, "save_score", {"score_path": value}, ok=False)
            assert result.is_error
        assert mock.commands == []

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_a_tilde_path_is_expanded(tmp_path, monkeypatch):
    monkeypatch.setenv("HOME", str(tmp_path))
    fake_converter(monkeypatch)

    async def scenario(c, mock):
        result = (
            await c.call_tool("save_score", {"score_path": "~/Home.mscz"})
        ).data
        assert result["file"] == str(tmp_path / "Home.mscz")
        assert (tmp_path / "Home.mscz").is_file()

    run_with_mock(scenario, MockScore(staves=2, measures=8))


# --- get_score_path and the file tools ---


def test_get_score_path_for_a_new_score_does_not_save(tmp_path):
    async def scenario(c, mock):
        result = (await c.call_tool("get_score_path", {})).data
        assert result["path"] == "" and result["saved"] is False
        assert result["candidates"] == []
        actions = actions_of(mock)
        assert "saveScore" not in actions and "getScorePath" not in actions

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_get_score_path_for_a_bound_score_lists_the_candidates(tmp_path):
    path, score = bound_score(tmp_path)
    older = tmp_path / "Older.mscz"
    shutil.copy(path, older)
    os.utime(older, (1_000_000, 1_000_000))
    list_as_recent(tmp_path, older, path)

    async def scenario(c, mock):
        result = (await c.call_tool("get_score_path", {})).data
        assert result["saved"] is True
        assert result["path"] == str(path)  # the newest first
        assert result["candidates"] == [str(path), str(older)]
        assert "saveScore" not in actions_of(mock)

    run_with_mock(scenario, score)


def test_find_files_with_score_id_looks_in_musescore_s_recent_files(
    tmp_path, monkeypatch
):
    path, _ = bound_score(tmp_path)
    data = tmp_path / "musescore-data"
    data.mkdir()
    (data / "recent_files.json").write_text(f'["{path}", "/does/not/exist.mscz"]')
    monkeypatch.setenv("MUSESCORE_DATA_DIR", str(data))
    assert find_files_with_score_id("mcp-bound-1") == [path]
    assert find_files_with_score_id("mcp-other") == []


def test_file_tools_on_a_new_score_point_to_save_score(tmp_path):
    async def scenario(c, mock):
        result = await call(c, "set_end_notes", {"lines": ["x"]}, ok=False)
        assert result.is_error
        assert "save_score" in result.content[0].text
        assert "saveScore" not in actions_of(mock) and mock.blocked_saves == 0

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_file_tools_work_after_save_score_created_the_file(
    tmp_path, monkeypatch
):
    fake_converter(monkeypatch)
    target = tmp_path / "Chart.mscz"

    async def scenario(c, mock):
        await c.call_tool("save_score", {"score_path": str(target)})
        result = (
            await c.call_tool(
                "set_score_header", {"title": "Chart", "composer": "Me"}
            )
        ).data
        assert result["file"] == str(target) and result["reopened"] is True
        assert mock.blocked_saves == 0
        save = [c for c in mock.commands if c["action"] == "saveScore"]
        assert save and all(c["params"] == {"fileKnown": True} for c in save)

    run_with_mock(scenario, MockScore(staves=2, measures=8))


def test_the_mock_enforces_the_save_guard():
    from mock_musescore import MockMuseScore

    mock = MockMuseScore(MockScore())
    result = mock.process_command({"action": "saveScore", "params": {}})
    assert result["code"] == "SAVE_NEEDS_FILE"
    with pytest.raises(ValueError):
        mock.process_command(
            {"action": "saveScore", "params": {"fileKnown": True}}
        )
    assert mock.blocked_saves == 1


# --- the CLI module ---


def make_executable(path: Path) -> Path:
    path.write_text("#!/bin/sh\n")
    path.chmod(0o755)
    return path


def test_find_musescore_cli_prefers_the_environment(tmp_path, monkeypatch):
    binary = make_executable(tmp_path / "mscore-custom")
    monkeypatch.setenv("MUSESCORE_BIN", str(binary))
    assert cli.find_musescore_cli() == str(binary)


def test_find_musescore_cli_none_means_no_musescore(monkeypatch):
    monkeypatch.setenv("MUSESCORE_BIN", "none")
    assert cli.find_musescore_cli() is None


def test_find_musescore_cli_falls_back_to_the_path(tmp_path, monkeypatch):
    binary = make_executable(tmp_path / "musescore4")
    monkeypatch.setenv("MUSESCORE_BIN", "")
    monkeypatch.setattr(cli, "_platform_candidates", lambda: [str(binary)])
    assert cli.find_musescore_cli() == str(binary)
    monkeypatch.setattr(cli, "_platform_candidates", lambda: [])
    assert cli.find_musescore_cli() is None


def test_convert_to_mscz_runs_the_cli_without_a_shell(tmp_path, monkeypatch):
    binary = make_executable(tmp_path / "mscore")
    monkeypatch.setenv("MUSESCORE_BIN", str(binary))
    src, dst = tmp_path / "in put.mxl", tmp_path / "out put.mscz"
    src.write_bytes(b"x")
    seen = {}

    def run(args, **kwargs):
        seen.update(args=args, kwargs=kwargs)
        shutil.copy(JAZZ, dst)  # the exit code is ignored: the file counts
        return subprocess.CompletedProcess(args, 1, "", "network error")

    monkeypatch.setattr(cli.subprocess, "run", run)
    assert cli.convert_to_mscz(src, dst, timeout=7) == dst
    assert seen["args"] == [str(binary), "-o", str(dst), str(src)]
    assert seen["kwargs"]["timeout"] == 7
    assert not seen["kwargs"].get("shell")


def test_convert_to_mscz_errors_are_clear(tmp_path, monkeypatch):
    binary = make_executable(tmp_path / "mscore")
    monkeypatch.setenv("MUSESCORE_BIN", str(binary))
    src, dst = tmp_path / "in.mxl", tmp_path / "out.mscz"
    src.write_bytes(b"x")

    def broken(args, **kwargs):  # exit code 0 but a corrupt output
        dst.write_bytes(b"not a zip")
        return subprocess.CompletedProcess(args, 0, "", "")

    monkeypatch.setattr(cli.subprocess, "run", broken)
    with pytest.raises(ToolError, match="did not write a valid .mscz"):
        cli.convert_to_mscz(src, dst)

    def slow(args, **kwargs):
        raise subprocess.TimeoutExpired(args, kwargs["timeout"])

    monkeypatch.setattr(cli.subprocess, "run", slow)
    with pytest.raises(ToolError, match="did not finish within 5 seconds"):
        cli.convert_to_mscz(src, dst, timeout=5)

    def cannot_start(args, **kwargs):
        raise PermissionError("denied")

    monkeypatch.setattr(cli.subprocess, "run", cannot_start)
    with pytest.raises(ToolError, match="Could not run"):
        cli.convert_to_mscz(src, dst)

    monkeypatch.setenv("MUSESCORE_BIN", "none")
    with pytest.raises(ToolError, match="MUSESCORE_BIN"):
        cli.convert_to_mscz(src, dst)

"""Tools that edit the open score's file, for what the plugin API can't do.

The flow is: the plugin saves the score, the file is backed up and edited here,
and the plugin closes and reopens it. The tab shows the change, but MuseScore's
undo history starts over, so every edit keeps a backup that restore_backup can
bring back.
"""

import asyncio
import os
import re
import shutil
import tempfile
import time
from pathlib import Path
from typing import (
    Annotated,
    Any,
    Callable,
    Dict,
    List,
    Literal,
    Optional,
    Tuple,
)

from fastmcp import FastMCP
from fastmcp.exceptions import ToolError
from pydantic import BaseModel, Field

from ..bars import BAR_HELP, Bar, BarNumbers, bar_numbers
from ..client import MuseScoreClient
from ..mscz import ScoreFile, ScoreFileError
from ..mscz import apply_measure_repeats as write_measure_repeats
from ..mscz import (
    set_instrument_transposition as write_instrument_transposition,
)
from ..mscz.cli import convert_to_mscz
from ..mscz.frames import header_texts, set_header, set_structure_page
from ..mscz.frames import set_end_notes as write_end_notes
from ..mscz.locate import (
    OpenPartError,
    backup_score,
    find_files_with_score_id,
    list_backups,
    locate_open_score,
    new_score_id,
    read_score_id,
    score_shape,
    write_score_id,
)
from ..mscz.measure_repeats import measure_lengths
from ..mscz.notation_xml import (
    add_breath_mark_xml,
    add_glissando_xml,
    set_instrument_sound_xml,
    set_staff_mute_xml,
)
from ..mscz.parts import detach_part, part_name
from ..mscz.rolls import simplify_roll as write_roll
from ..mscz.staff_metadata import set_staff_metadata as write_staff_metadata
from .formatting import drum_pitches

# Files found or created for each score ID during this server session
KNOWN_PATHS: Dict[str, Path] = {}

# Part files made by open_score_path(reopen_part=False) that are not open in MuseScore yet: the score to fall back
# to if MuseScore refuses them (the full score the part was open in)
PART_SOURCES: Dict[Path, Path] = {}

EXPORT_FORMATS = frozenset({"pdf", "svg", "png", "mxl", "musicxml"})
"""Formats supported by the plugin's ``writeScore`` export route."""

# MuseScore crashed when a score was closed again ~0.3 s after opening it (while Muse Sounds was still loading):
# reopens are spaced by at least this many seconds
REOPEN_GAP = 4.0
_last_reopen = 0.0


def adoptable_file(path: Path, info: Dict) -> bool:
    """Tell whether an existing file is certainly the open score's own file.

    A score opened from a file has no score ID in that file until the plugin
    first saves it, so the ID search cannot find it. The file is accepted when
    it carries no ID of its own, is named after the open score and has its
    number of staves and measures. Only then is it safe to save the score
    without a dialog.

    Args:
        path (Path): The file the caller says holds the open score.
        info (Dict): The plugin's scoreFileInfo of the open score.

    Returns:
        adoptable (bool): True if the file can be taken for the score's file.
    """
    try:
        if not path.is_file() or read_score_id(path) is not None:
            return False
        name = str(info.get("scoreName") or "").strip().lower()
        if not name or name != path.stem.lower():
            return False
        return score_shape(path) == (
            info.get("numStaves", 0),
            info.get("numMeasures", 0),
        )
    except ScoreFileError:
        return False


async def save_bound_score(
    client: MuseScoreClient,
    score_id: str,
    info: Dict,
    bound: List[Path],
    explicit: Optional[str] = None,
    reopen_part: bool = True,
) -> Path:
    """Save the open score into the file it is bound to, and return that file.

    Only call this when a file for the score is known to exist: the plugin's
    saveScore opens a modal Save dialog for a score without a file, which blocks
    the plugin until a person answers it.

    Args:
        client (MuseScoreClient): The client to the plugin.
        score_id (str): The open score's score ID.
        info (Dict): The plugin's scoreFileInfo of the open score.
        bound (List[Path]): The existing files that belong to the score.
        explicit (Optional[str]): A score file given by the user, checked
            instead of searching.
        reopen_part (bool): Whether to open a part's new file right away.

    Returns:
        path (Path): The score file, matching the open score's staves and
            measures.

    Raises:
        ToolError: If the file cannot be found or does not match the open score.
    """
    await client.request("saveScore", {"fileKnown": True})
    known = list(bound)
    if score_id in KNOWN_PATHS:
        known.append(KNOWN_PATHS[score_id])
    shape = (info.get("numStaves", 0), info.get("numMeasures", 0))
    try:
        path = locate_open_score(
            score_id, *shape, explicit=explicit, known=known
        )
    except OpenPartError as part:
        return await open_part_as_score(
            client, part.path, part.entry, shape, reopen_part
        )
    except ScoreFileError as e:
        raise ToolError(str(e))
    KNOWN_PATHS[score_id] = path
    return path


async def open_score_path(
    client: MuseScoreClient,
    score_path: Optional[str] = None,
    reopen_part: bool = True,
) -> Path:
    """Save the open score and return its file.

    The file is identified by the score ID the plugin keeps in its metadata. The
    plugin cannot tell whether a score has a file, so the files that carry the
    ID are looked up first, without saving; only if there is one is the score
    saved (silently). A file is only returned if it carries the open score's ID
    and has its number of staves and measures. If the open score is a part tab,
    the part becomes a file of its own; with reopen_part=False it is not opened
    yet (the caller edits it and reopens it once, see PART_SOURCES).

    Args:
        client (MuseScoreClient): The client to the plugin.
        score_path (Optional[str]): A score file given by the user, checked
            instead of searching.
        reopen_part (bool): Whether to open a part's new file right away.

    Returns:
        path (Path): The score file.

    Raises:
        ToolError: If the score has no file yet (save_score creates one), or the
            file cannot be found or does not match the open score.
    """
    score_id = (await client.request("ensureScoreId"))["scoreId"]
    info = await client.request("scoreFileInfo")
    known = [KNOWN_PATHS[score_id]] if score_id in KNOWN_PATHS else []
    explicit = Path(score_path).expanduser() if score_path else None
    bound = find_files_with_score_id(
        score_id, known + ([explicit] if explicit else [])
    )
    if not bound and explicit is not None and adoptable_file(explicit, info):
        bound = [explicit]
    if not bound:
        raise ToolError(
            "The open score has not been saved to a file yet, or its file cannot be found. Call "
            "save_score(score_path=...) with the path it should be saved to (an existing file of this "
            "score is fine too), then run this tool again."
        )
    return await save_bound_score(
        client, score_id, info, bound, score_path, reopen_part
    )


def part_file_name(source: Path, name: str) -> Path:
    """Name the part's score file: <score> - <part>.mscz next to `source`.

    Numbered if taken. Long part names ("Player | Kit | Drums") are cut to their
    last segment; a score already named after the part (a Save As "... - Drums"
    of the full score) gives "... - Drums only".

    Args:
        source (Path): The score file that holds the part.
        name (str): The part's name.

    Returns:
        target (Path): A file name that is not taken yet.
    """
    label = (
        re.sub(r'[\\/:*?"<>|]+', "-", name.split("|")[-1]).strip(" -.")
        or "part"
    )
    stem = source.stem
    if stem.lower().endswith(f" - {label.lower()}"):
        stem, label = stem[: -len(label) - 3], f"{label} only"
    target = source.with_name(f"{stem} - {label}.mscz")
    n = 2
    while target.exists():
        target = source.with_name(f"{stem} - {label} ({n}).mscz")
        n += 1
    return target


def explicit_score_path(value: str, *, must_exist: bool = True) -> Path:
    """Validate and normalize an explicit MuseScore file path.

    Args:
        value (str): User-provided path.
        must_exist (bool): Require an existing regular file.

    Returns:
        path (Path): Expanded, absolute path.

    Raises:
        ToolError: If the path is empty, has an unsupported suffix, or does not
            meet the existence requirement.
    """
    if not isinstance(value, str) or not value.strip():
        raise ToolError("path must be an explicit non-empty file path")
    path = Path(value).expanduser()
    if path.suffix.lower() not in {".mscz", ".mscx"}:
        raise ToolError("Score paths must end in .mscz or .mscx")
    path = path.absolute()
    if must_exist and not path.is_file():
        raise ToolError(f"Score file not found: {path}")
    return path


def explicit_export_path(path_value: str, format: str, overwrite: bool) -> Path:
    """Validate an explicit export destination and its format."""
    path = Path(path_value).expanduser()
    fmt = format.lower().lstrip(".")
    if fmt not in EXPORT_FORMATS:
        raise ToolError(
            f"Unsupported export format {format!r}; use one of "
            f"{', '.join(sorted(EXPORT_FORMATS))}"
        )
    if path.suffix.lower().lstrip(".") != fmt:
        raise ToolError(
            f"Export path suffix must match format {fmt!r}: {path.name}"
        )
    path = path.absolute()
    if not path.parent.is_dir():
        raise ToolError(f"Export directory does not exist: {path.parent}")
    if path.exists() and not overwrite:
        raise ToolError(f"{path} already exists; pass overwrite=True to replace it")
    if path.exists() and not path.is_file():
        raise ToolError(f"Export path is not a regular file: {path}")
    return path


async def open_part_as_score(
    client: MuseScoreClient,
    source: Path,
    entry: str,
    shape: Tuple[int, int],
    reopen: bool = True,
) -> Path:
    """Open a part tab of `source` as a score file of its own.

    The open score is a part tab of `source`: file edits can't touch a part
    alone (it is linked to the full score), so the part becomes a score file of
    its own, opened in place of the full score (now, or by the caller's own
    reopen after its edit when `reopen` is False). The full score is backed up
    first.

    Args:
        client (MuseScoreClient): The client to the plugin.
        source (Path): The score file that holds the part.
        entry (str): The part's archive entry (Excerpts/...mscx).
        shape (Tuple[int, int]): The open score's staves and measures, to check
            the new file against.
        reopen (bool): Whether to open the new file right away.

    Returns:
        target (Path): The new score file.

    Raises:
        ToolError: If the part's file does not match the open score, or
            MuseScore does not reopen it.
    """
    target = part_file_name(source, part_name(source, entry))
    detach_part(source, entry, target)
    if score_shape(target) != tuple(shape):
        found = score_shape(target)
        target.unlink()
        raise ToolError(
            f"The open score is a part of {source.name}, but the saved part has {found[0]} staves and "
            f"{found[1]} bars instead of {shape[0]} and {shape[1]}; nothing was changed."
        )
    backup_score(source)
    score_id = new_score_id()
    write_score_id(target, score_id)
    KNOWN_PATHS[score_id] = target
    if not reopen:
        PART_SOURCES[target] = source
        return target
    reopened = await reopen_in_place(client, target, fallback=source)
    if not reopened["reopened"]:
        raise ToolError(
            f"The open score was a part of {source.name}; it was saved as {target}, but "
            f"{reopened['next_step']}"
        )
    return target


async def reopen_in_place(
    client: MuseScoreClient, path: Path, fallback: Optional[Path] = None
) -> Dict:
    """Close the open score and open a file in the same window.

    MuseScore 4 opens a second score in a new window, out of the plugin's reach,
    so the current score is closed first. Afterwards the score ID now open is
    compared with the one stored in the file, to check that the plugin is
    attached to it. If `path` cannot be opened, the plugin reopens `fallback`
    (default: `path` itself, i.e. the score just closed). Reopens are spaced by
    REOPEN_GAP seconds.

    Args:
        client (MuseScoreClient): The client to the plugin.
        path (Path): The score file to open.
        fallback (Optional[Path]): The file to reopen if `path` cannot be
            opened.

    Returns:
        result (Dict): "reopened" (bool), and if False a "next_step" telling the
            user what to do.
    """
    global _last_reopen
    expected = read_score_id(path)
    fallback = fallback if fallback is not None else PART_SOURCES.get(path)
    params = {"path": str(path), "fallbackPath": str(fallback or path)}
    wait = _last_reopen + REOPEN_GAP - time.monotonic()
    if wait > 0:
        await asyncio.sleep(wait)
    try:
        result = await client.request("reopenScore", params)
        _last_reopen = time.monotonic()
        if result.get("success"):
            info = await client.request("scoreFileInfo")
            if not expected or info.get("scoreId") == expected:
                PART_SOURCES.pop(path, None)
                return {"reopened": True}
    except ToolError:
        _last_reopen = time.monotonic()
    return {
        "reopened": False,
        "next_step": (
            f"MuseScore did not reopen {path} where the plugin can reach it. In MuseScore, close any score "
            f"without saving, open {path} (File > Open Recent) and run Plugins > MuseScore API Server again."
        ),
    }


def checked_save_path(value: str) -> Path:
    """Validate the destination of save_score.

    Args:
        value (str): The path the agent gave.

    Returns:
        path (Path): Expanded, absolute path of a .mscz or .mscx file whose
            folder exists.

    Raises:
        ToolError: If the path is empty, has another suffix, is a directory, or
            its folder does not exist.
    """
    path = explicit_score_path(value, must_exist=False)
    if path.is_dir():
        raise ToolError(f"{path} is a folder; give a .mscz file path")
    if not path.parent.is_dir():
        raise ToolError(
            f"The folder {path.parent} does not exist; create it first or choose another path"
        )
    return path


def replace_file(source: Path, target: Path) -> None:
    """Put a copy of `source` at `target`, replacing what is there.

    The copy is written next to `target` first, so a failure never leaves a
    half-written score behind.

    Args:
        source (Path): The file to copy; its modification time is kept.
        target (Path): The destination.
    """
    staging = target.with_name(f".{target.name}.{uuid_hex()}.tmp")
    try:
        shutil.copy2(source, staging)
        os.replace(staging, target)
    finally:
        staging.unlink(missing_ok=True)


def uuid_hex() -> str:
    """Return a short random string for temporary file names."""
    return new_score_id()[4:]


async def save_score_at(
    client: MuseScoreClient, path: Path, overwrite: bool, reopen: bool
) -> Dict:
    """Make sure the open score is persisted at exactly `path`.

    A score that already has a file (found by its score ID) is saved there
    with MuseScore's own save, which is silent and lossless, and copied to
    `path` if that is another file. A new score has no file, and the plugin
    can neither save it under a name nor call its Save command without a modal
    dialog, so it is exported as MusicXML, converted to a score file by
    MuseScore's command line, and reopened from that file.

    Args:
        client (MuseScoreClient): The client to the plugin.
        path (Path): The destination, from checked_save_path.
        overwrite (bool): Whether another existing file at `path` may be
            replaced.
        reopen (bool): For a new score: whether to open the new file in place
            of the open score (so MuseScore saves to it from now on).

    Returns:
        result (Dict): "success", "operation" ("save", "save_as" or "create"),
            "file", "fidelity" and, as the case may be, "reopened", "source",
            "warnings".

    Raises:
        ToolError: If `path` is taken by another file, the file cannot be found
            or written, or does not match the open score.
    """
    score_id = (await client.request("ensureScoreId"))["scoreId"]
    info = await client.request("scoreFileInfo")
    known = [KNOWN_PATHS[score_id]] if score_id in KNOWN_PATHS else []
    bound = find_files_with_score_id(
        score_id, known + ([path] if path.exists() else [])
    )
    if not bound and path.is_file() and adoptable_file(path, info):
        bound = [path]
    if bound:
        return await save_bound_at(client, path, score_id, info, bound, overwrite)
    return await create_score_file(
        client, path, score_id, info, overwrite, reopen
    )


async def save_bound_at(
    client: MuseScoreClient,
    path: Path,
    score_id: str,
    info: Dict,
    bound: List[Path],
    overwrite: bool,
) -> Dict:
    """Save a score that has a file, and copy it to `path` if that differs.

    Args:
        client (MuseScoreClient): The client to the plugin.
        path (Path): The requested destination.
        score_id (str): The open score's score ID.
        info (Dict): The plugin's scoreFileInfo of the open score.
        bound (List[Path]): The existing files that belong to the score.
        overwrite (bool): Whether another existing file at `path` may be
            replaced.

    Returns:
        result (Dict): See save_score_at.

    Raises:
        ToolError: If the copy would replace another file, or the file cannot
            be found or does not match the open score.
    """
    current = await save_bound_score(client, score_id, info, bound)
    if current.resolve() == path.resolve():
        return {
            "success": True,
            "operation": "save",
            "file": str(current),
            "fidelity": "full",
            "saved": True,
        }
    if path.suffix.lower() != current.suffix.lower():
        raise ToolError(
            f"The score is saved in {current} ({current.suffix}); it cannot be copied to a {path.suffix} "
            "file. Use a path with the same suffix."
        )
    if path.exists() and not overwrite:
        raise ToolError(
            f"{path} already exists; pass overwrite=True to replace it. The score itself was saved in {current}."
        )
    if path.exists() and not path.is_file():
        raise ToolError(f"{path} is not a regular file")
    replace_file(current, path)
    return {
        "success": True,
        "operation": "save_as",
        "file": str(path),
        "source": str(current),
        "fidelity": "full",
        "saved": True,
        "note": f"The open score stays bound to {current}; {path} is a copy.",
    }


async def create_score_file(
    client: MuseScoreClient,
    path: Path,
    score_id: str,
    info: Dict,
    overwrite: bool,
    reopen: bool,
) -> Dict:
    """Write a score that has no file yet to `path`, through MusicXML.

    Args:
        client (MuseScoreClient): The client to the plugin.
        path (Path): The new score file.
        score_id (str): The open score's score ID.
        info (Dict): The plugin's scoreFileInfo of the open score.
        overwrite (bool): Whether an existing file at `path` may be replaced.
        reopen (bool): Whether to open the new file in place of the open score.

    Returns:
        result (Dict): See save_score_at.

    Raises:
        ToolError: If `path` is taken, the export or conversion fails, or the
            converted file does not match the open score.
    """
    if path.exists() and not overwrite:
        raise ToolError(
            f"{path} already exists and is not this score's file; pass overwrite=True to replace it, "
            "or choose another path."
        )
    if path.exists() and not path.is_file():
        raise ToolError(f"{path} is not a regular file")
    shape = (info.get("numStaves", 0), info.get("numMeasures", 0))
    warnings = [
        "This first save went through MusicXML: a few MuseScore-only details (e.g. highlights, boxed labels, "
        "some layout) may be lost. Later saves are lossless."
    ]
    with tempfile.TemporaryDirectory(prefix="mcp-musescore-") as tmp:
        exported = Path(tmp) / "score.mxl"
        await client.request(
            "exportScore", {"path": str(exported), "format": "mxl"}
        )
        if not exported.is_file():
            raise ToolError(
                "MuseScore did not write the MusicXML export; the score was not saved."
            )
        converted = convert_to_mscz(exported, Path(tmp) / path.name)
        try:
            if read_score_id(converted) != score_id:
                write_score_id(converted, score_id)
            found = score_shape(converted)
        except ScoreFileError as e:
            raise ToolError(f"The converted file is not a valid score: {e}")
        if found != shape:
            raise ToolError(
                f"The converted file has {found[0]} staves and {found[1]} bars, but the open score has "
                f"{shape[0]} and {shape[1]}; nothing was written. Save it once in MuseScore with File > Save."
            )
        replace_file(converted, path)
    result: Dict[str, Any] = {
        "success": True,
        "operation": "create",
        "file": str(path),
        "fidelity": "musicxml-roundtrip",
        "saved": True,
        "reopened": False,
    }
    if reopen:
        reopened = await reopen_in_place(client, path)
        result["reopened"] = reopened["reopened"]
        if reopened["reopened"]:
            KNOWN_PATHS[score_id] = path
        else:
            result["next_step"] = reopened["next_step"]
            warnings.append(
                "The file was written but MuseScore did not reopen it, so the open score is still not bound to it."
            )
    else:
        warnings.append(
            "reopen=False: the open score is not bound to the new file yet; open it (open_score) before "
            "using tools that edit the file."
        )
    result["warnings"] = warnings
    return result


class RepeatGroup(BaseModel):
    start: Bar = Field(
        description=f"First bar to turn into repeat signs, {BAR_HELP}"
    )
    end: Optional[Bar] = Field(
        None,
        description="Last bar, inclusive. Defaults to one sign's worth of bars from start.",
    )
    bars: Literal[1, 2, 4] = Field(
        1,
        description="Size of each sign: 1, 2 or 4 bars; start..end is split into signs of this size",
    )


def split_groups(groups: List[RepeatGroup], bars: BarNumbers) -> List[tuple]:
    """Split the requested runs of bars into single measure-repeat signs.

    Args:
        groups (List[RepeatGroup]): The requested runs, bars as printed.
        bars (BarNumbers): The score's printed bar numbers.

    Returns:
        pairs (List[tuple]): The (first measure's position, size) of every sign.

    Raises:
        ToolError: If a bar is not printed so, or a run cannot be split into
            signs of its size.
    """
    pairs = []
    for g in groups:
        first = bars.position(g.start)
        last = bars.position(g.end) if g.end is not None else first + g.bars - 1
        length = last - first + 1
        if length < 1 or length % g.bars:
            raise ToolError(
                f"Bars {g.start if g.end is None else f'{g.start}-{g.end}'} cannot be split into "
                f"{g.bars}-bar repeat signs"
            )
        pairs += [(start, g.bars) for start in range(first, last + 1, g.bars)]
    return pairs


BARS_IN_TEXT = re.compile(r"\b([Bb])ar(s?) (\d+)(?:-(\d+))?\b")
"""A bar (or range) named by position in a file edit's report."""


def printed_report(report: Dict, bars: BarNumbers) -> Dict:
    """Rename the measures in a file edit's report as printed.

    Args:
        report (Dict): The report of apply_measure_repeats or simplify_roll in
            src.mscz, measures by position.
        bars (BarNumbers): The score's printed bar numbers.

    Returns:
        report (Dict): The same report, bars as printed.
    """

    def text(value: str) -> str:
        def bar(match: re.Match) -> str:
            first = int(match.group(3))
            last = int(match.group(4) or first)
            if not 1 <= first <= last <= len(bars.labels):
                return match.group(0)
            return (
                f"{match.group(1)}ar{match.group(2)} {bars.span(first, last)}"
            )

        return bars.relabel_text(BARS_IN_TEXT.sub(bar, value))

    out = dict(report)
    for key in ("applied", "unchanged", "skipped"):
        if key in out:
            out[key] = [
                {
                    **entry,
                    "start": bars.label(entry["start"]),
                    "end": bars.label(entry["end"])
                    if 1 <= entry["end"] <= len(bars.labels)
                    else entry["end"],
                    **(
                        {"reason": text(entry["reason"])}
                        if "reason" in entry
                        else {}
                    ),
                }
                if 1 <= entry["start"] <= len(bars.labels)
                else entry
                for entry in out[key]
            ]
    for key in ("kept_layout_breaks", "measures"):
        if key in out:
            out[key] = [bars.label(m) for m in out[key]]
    for key in ("dropped", "start_moved_back"):
        if key in out:
            out[key] = bars.relabel(out[key])
    return out


def setup_score_file_tools(mcp: FastMCP, client: MuseScoreClient) -> None:
    """Register the tools that edit the score file on disk.

    Args:
        mcp (FastMCP): The server to register the tools on.
        client (MuseScoreClient): The client the tools send their commands
            through.
    """

    async def reopen(path: Path) -> Dict:
        """Reopen a file in place of the open score, through this client.

        Args:
            path (Path): The score file to open.

        Returns:
            result (Dict): The result of reopen_in_place.
        """
        return await reopen_in_place(client, path)

    @mcp.tool(
        description=(
            "Make sure the open score is saved in a file at exactly score_path (.mscz or .mscx; the folder must "
            "exist). A score that already has a file is saved there silently and, if score_path is another "
            "file, copied to it (a lossless Save As; an existing different file is only replaced with "
            "overwrite=True). A brand-new score has no file: it is written to score_path by exporting MusicXML "
            "and converting it with MuseScore's command line (set MUSESCORE_BIN if it is not found), then "
            "reopened from that file so later saves are silent and lossless. That first save goes through "
            "MusicXML, so a few MuseScore-only details (highlights, boxed labels) may be lost; the reply says "
            "so. The file tools (set_score_header, set_end_notes, ...) need the score to have a file: call this "
            "first. This never opens a Save dialog."
        ),
        tags={"score", "file"},
    )
    async def save_score(
        score_path: Annotated[
            str,
            "Where the score must be saved: an absolute .mscz or .mscx path in an existing folder",
        ],
        overwrite: Annotated[
            bool,
            "Replace a different existing file at score_path (never needed to save into the score's own file)",
        ] = False,
        reopen: Annotated[
            bool,
            "For a new score: reopen it from the new file so MuseScore saves there from now on. Leave it on.",
        ] = True,
    ):
        path = checked_save_path(score_path)
        return await save_score_at(client, path, overwrite, reopen)

    @mcp.tool(
        description=(
            "Open an explicit existing .mscz or .mscx score in the plugin's "
            "current window. The current score is saved and used as a fallback "
            "if the target cannot be reopened; unsaved scores are refused."
        ),
        tags={"score", "file"},
    )
    async def open_score(
        path: Annotated[str, "Explicit existing .mscz or .mscx path"]
    ):
        target = explicit_score_path(path)
        current = await open_score_path(client)
        result = await reopen_in_place(client, target, fallback=current)
        if not result.get("reopened"):
            raise ToolError(result.get("next_step", f"Could not open {target}"))
        info = await client.request("scoreFileInfo")
        return {
            "success": True,
            "operation": "open",
            "file": str(target),
            "scoreName": info.get("scoreName", ""),
            "numMeasures": info.get("numMeasures"),
            "numStaves": info.get("numStaves"),
        }

    @mcp.tool(
        description=(
            "Find the file of the open score without saving anything: path is its file (the most recently "
            "saved one if there are several), '' if it has none, saved says whether one was found, candidates "
            "lists all files carrying this score's identity. A new score has no file until save_score writes "
            "one; a score opened from a file is only recognised after it was saved through this server once."
        ),
        tags={"score", "file"},
        annotations={"readOnlyHint": True},
    )
    async def get_score_path():
        score_id = (await client.request("ensureScoreId"))["scoreId"]
        known = [KNOWN_PATHS[score_id]] if score_id in KNOWN_PATHS else []
        found = find_files_with_score_id(score_id, known)
        return {
            "success": True,
            "path": str(found[0]) if found else "",
            "saved": bool(found),
            "candidates": [str(p) for p in found],
        }

    @mcp.tool(
        description=(
            "Export the open score to an explicit PDF, SVG, PNG, MXL, or "
            "MusicXML path using MuseScore's plugin export route. The path suffix "
            "must match format. Existing files are preserved unless overwrite=True. "
            "MuseScore's writeScore route cannot write .mscz or .mscx files."
        ),
        tags={"score", "file"},
    )
    async def export_score(
        path: Annotated[str, "Explicit export destination path"],
        format: Annotated[
            Literal["pdf", "svg", "png", "mxl", "musicxml"],
            "Export format; must match the path suffix",
        ],
        overwrite: Annotated[
            bool, "Replace an existing destination file"
        ] = False,
    ):
        target = explicit_export_path(path, format, overwrite)
        existed = target.exists()
        result = await client.request(
            "exportScore", {"path": str(target), "format": format}
        )
        return {
            "success": True,
            "operation": "export",
            "path": str(target),
            "format": format,
            "overwritten": existed,
            **result,
        }

    async def edit_file(
        score_path: Optional[str],
        edit: Callable[[ScoreFile], Tuple[bool, Dict]],
        bars: Optional[BarNumbers] = None,
    ) -> Dict:
        """Apply an edit to the open score's file, then back up and reload.

        The open score is saved first. If the edit changed the score, the old
        file is backed up and the new one written and reopened in MuseScore.

        Args:
            score_path (Optional[str]): A score file given by the user. Defaults
                to the open score's own file.
            edit (Callable[[ScoreFile], Tuple[bool, Dict]]): The edit; it
                returns whether it changed the score, and its report.
            bars (Optional[BarNumbers]): The score's printed bar numbers, to
                name the measures in the edit's errors as printed.

        Returns:
            result (Dict): The edit's report, with "file", and if changed
                "backup", "reopened" and "undo"; else a "message".

        Raises:
            ToolError: If the file cannot be found or the edit fails.
        """
        # A part tab becomes a file of its own: edit that file first, then open it once (two quick reopens
        # crashed MuseScore)
        path = await open_score_path(client, score_path, reopen_part=False)
        try:
            score = ScoreFile(path)
            changed, report = edit(score)
        except ScoreFileError as e:
            if path in PART_SOURCES:
                await reopen(path)
            raise ToolError(bars.relabel_text(str(e)) if bars else str(e))
        result = {"file": str(path), **report}
        if not changed:
            if path in PART_SOURCES:
                result.update(await reopen(path))
            result["message"] = "Nothing to change; the score was not reloaded."
            return result

        result["backup"] = str(backup_score(path))
        score.save()
        result.update(await reopen(path))
        result["undo"] = (
            "restore_backup() brings back the version before this change."
        )
        return result

    @mcp.tool(
        description=(
            "Turn bars of one staff into measure-repeat signs (1-, 2- or 4-bar) automatically. MuseScore's plugin "
            "API cannot place these signs, so this saves the score, backs the file up, writes the signs into the "
            "file and reloads it in MuseScore. The reload resets MuseScore's undo history: use restore_backup to undo. "
            "Each sign repeats the bars just before it, and the replaced bars' notes are deleted. Bars with ties or "
            "slurs crossing their barlines are skipped and reported. Pass all groups for a staff in one call."
        ),
        tags={"structure"},
    )
    async def apply_measure_repeats(
        staff: Annotated[int, "Staff index (0-based)"],
        groups: Annotated[
            List[RepeatGroup],
            f'Runs of bars to replace, {BAR_HELP}, e.g. [{{"start": 7, "end": 12, "bars": 1}}]',
        ],
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        bars = await bar_numbers(client)
        pairs = split_groups(groups, bars)

        def edit(score: ScoreFile):
            """Write the measure-repeat signs into the score.

            Args:
                score (ScoreFile): The score.

            Returns:
                outcome (Tuple[bool, Dict]): Whether a group was applied, and
                    the report.
            """
            report = write_measure_repeats(score, staff, pairs)
            return bool(report["applied"]), printed_report(report, bars)

        return await edit_file(score_path, edit, bars)

    @mcp.tool(
        description=(
            "Set an instrument's written-to-sounding transposition in the score file. "
            "The staff is matched to exactly one Part/Instrument, and the required "
            "instrument_id prevents editing the wrong instrument. Missing XML fields "
            "are created and reported as warnings. The score is backed up and reloaded; "
            "use restore_backup to undo."
        ),
        tags={"staff", "formatting"},
    )
    async def set_instrument_transposition(
        staff: Annotated[int, "Staff index (0-based)"],
        instrument_id: Annotated[
            str, "Expected MuseScore instrumentId for this staff"
        ],
        transpose_diatonic: Annotated[
            int, "Diatonic transposition interval, in scale steps"
        ],
        transpose_chromatic: Annotated[
            int, "Chromatic transposition interval, in semitones"
        ],
        instrument_name: Annotated[
            str,
            "Optional exact long, short, or track name to verify as well",
        ] = "",
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the open score.",
        ] = None,
    ):
        def edit(score: ScoreFile):
            return write_instrument_transposition(
                score,
                staff,
                instrument_id,
                transpose_diatonic,
                transpose_chromatic,
                instrument_name,
            )

        return await edit_file(score_path, edit)

    @mcp.tool(
        description=(
            "Set a staff's long name, short name, or track name in the score file. "
            "The score is backed up and reloaded; use restore_backup to undo."
        ),
        tags={"staff", "metadata", "file"},
    )
    async def set_staff_metadata(
        staff: Annotated[int, "Staff index (0-based)"],
        part_name: Annotated[Optional[str], "New long/part name; omit to keep"] = None,
        short_name: Annotated[Optional[str], "New short name; omit to keep"] = None,
        track_name: Annotated[Optional[str], "New track name; omit to keep"] = None,
        score_path: Annotated[Optional[str], "Path of the score file"] = None,
    ):
        def edit(score: ScoreFile):
            return write_staff_metadata(
                score, staff, part_name, short_name, track_name
            )

        return await edit_file(score_path, edit)

    @mcp.tool(
        description=(
            "Rewrite a cymbal roll (a run of repeated or tied cymbal notes, e.g. a crash swell) as one long note "
            "per bar, tied across barlines, with a tremolo: the same sound with far fewer symbols. The roll starts "
            "on start_beat of start_measure (default beat 1; earlier notes in that bar stay as written) and ends "
            "at the end of end_measure, or after end_beat in it. Lengths that no single note value can hold are "
            "written as tied notes. Notes of the first chord that are not part of the roll (e.g. a kick) move to "
            "voice 2 with their own length. Refuses (changing nothing) if other notes or rests sit inside the roll "
            "or it doesn't start and end where notes do. Edits the score file and reloads it (undo with restore_backup)."
        ),
        tags={"formatting"},
    )
    async def simplify_roll(
        staff: Annotated[int, "Staff index (0-based)"],
        start_measure: Annotated[Bar, f"Bar the roll starts in, {BAR_HELP}"],
        end_measure: Annotated[Bar, "Bar the roll ends in"],
        end_beat: Annotated[
            Optional[float],
            "Last beat of the roll in end_measure, inclusive (a beat is the time signature's denominator, e.g. an "
            "eighth in 12/8, so the first two dotted quarters are end_beat=6). Defaults to the end of the bar.",
        ] = None,
        drums: Annotated[
            List[str], 'Drums that roll, e.g. ["crash"] or ["ride"]'
        ] = ["crash"],
        pitches: Annotated[
            Optional[List[int]], "MIDI pitches that roll, instead of drums"
        ] = None,
        slashes: Annotated[int, "Tremolo slashes (3 = a roll)"] = 3,
        start_beat: Annotated[
            float,
            "Beat of start_measure where the roll starts (1-based, same beat unit as end_beat, so 7 is the 7th "
            "eighth in 12/8; fractions allowed). Defaults to 1.",
        ] = 1,
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        roll_pitches = pitches or drum_pitches(drums)
        bars = await bar_numbers(client)
        first, last = bars.bounds(start_measure, end_measure)

        def edit(score: ScoreFile):
            """Rewrite the roll in the score.

            Args:
                score (ScoreFile): The score.

            Returns:
                outcome (Tuple[bool, Dict]): True, and the report.

            Raises:
                ToolError: If the staff or measure range does not exist.
            """
            if not 0 <= staff < len(score.staves()):
                raise ToolError(f"Staff {staff} does not exist")
            signatures = measure_lengths(
                score.staves()[staff], score.staves()[0]
            )
            if not 1 <= first <= last <= len(signatures):
                raise ToolError(
                    f"Bars {start_measure}-{end_measure} are not in staff {staff}"
                )

            def beat_ticks(measure: int):
                """Return the length of a beat in a measure, in ticks.

                Args:
                    measure (int): The measure's position, 1-based.

                Returns:
                    ticks (float): The ticks of one beat (the time signature's
                        denominator).
                """
                return 1920 / int(signatures[measure - 1].split("/")[1])

            end_ticks = (
                round(end_beat * beat_ticks(last))
                if end_beat is not None
                else None
            )
            start_ticks = round((start_beat - 1) * beat_ticks(first))
            report = write_roll(
                score,
                staff,
                first,
                last,
                end_ticks,
                roll_pitches,
                slashes,
                start_ticks,
            )
            return True, printed_report(report, bars)

        return await edit_file(score_path, edit, bars)

    @mcp.tool(
        description=(
            "Tidy the title frame at the top of the score: title, subtitle, composer, lyricist and the part name "
            "shown top-left in part scores (a long part name such as 'Player | Kit | Drums' runs into the title). "
            "Leave a field out to keep it, pass an empty string to remove it. Edits the score file and reloads it "
            "(undo with restore_backup)."
        ),
        tags={"formatting"},
    )
    async def set_score_header(
        title: Annotated[Optional[str], "Title (e.g. the song name)"] = None,
        subtitle: Annotated[
            Optional[str], 'Subtitle (e.g. "Drum chart")'
        ] = None,
        composer: Annotated[
            Optional[str], "Composer / artist, shown top-right"
        ] = None,
        lyricist: Annotated[
            Optional[str], "Lyricist, shown top-left under the part name"
        ] = None,
        part_name: Annotated[
            Optional[str],
            'Part name shown top-left (e.g. "Drums"); "" removes it',
        ] = None,
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        fields = {
            "title": title,
            "subtitle": subtitle,
            "composer": composer,
            "lyricist": lyricist,
            "part_name": part_name,
        }
        if all(v is None for v in fields.values()):
            raise ToolError(
                "Pass at least one of title, subtitle, composer, lyricist, part_name"
            )

        def edit(score: ScoreFile):
            """Set the title frame texts in the score.

            Args:
                score (ScoreFile): The score.

            Returns:
                outcome (Tuple[bool, Dict]): Whether a text changed, and the
                    changes and resulting header.
            """
            before = header_texts(score)
            changes = set_header(score, **fields)
            changed = any(
                header_texts(score).get(k) != before.get(k) for k in fields
            )
            return changed, {"changes": changes, "header": header_texts(score)}

        return await edit_file(score_path, edit)

    @mcp.tool(
        description=(
            "Print notes at the end of the score, in a text frame after the last bar: a bold heading and one line "
            "per item, e.g. a summary of how a chart differs from the original (what was collapsed, which "
            "differences were dropped, what stays written out). Replaces notes added before (the report's `previous` "
            "lists them), so it can be re-run; append=True keeps their lines and adds the new ones; no heading and "
            "no lines removes them. Edits the score file and reloads it (undo with restore_backup)."
        ),
        tags={"formatting"},
    )
    async def set_end_notes(
        lines: Annotated[
            List[str],
            'Lines of text, e.g. ["Verses 1-3: groove x9 each", "Dropped: open-hat endings"]',
        ],
        heading: Annotated[
            str, "Bold heading above the lines"
        ] = "Changes from the original",
        append: Annotated[
            bool,
            "Keep the lines already printed and add these after them (skipping repeats), e.g. when finishing a chart made in an earlier session",
        ] = False,
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        def edit(score: ScoreFile):
            """Write the end notes into the score.

            Args:
                score (ScoreFile): The score.

            Returns:
                outcome (Tuple[bool, Dict]): True, and the report.
            """
            report = write_end_notes(score, heading, lines, append)
            return True, report

        return await edit_file(score_path, edit)

    @mcp.tool(
        description=(
            "Print the song structure as a table on a new page at the end of the score, after the end notes: the "
            "song and artist under the heading (taken from the title frame unless given), then one row per section "
            "with its bars (as played), groove and fills, and the total. Get the rows from song_structure and give "
            "grooves and fills musical names. Replaces a structure page added "
            "before; no rows removes it. Edits the score file and reloads it (undo with restore_backup)."
        ),
        tags={"formatting"},
    )
    async def set_song_structure(
        rows: Annotated[
            List[Dict[str, Any]],
            'One per section: {"section": "Verse 1", "bars": 16, "groove": "Verse '
            'shuffle", "fill": "Tom fill into chorus"}',
        ],
        heading: Annotated[str, "Page heading"] = "Song structure",
        song: Annotated[
            Optional[str],
            "Song name under the heading. Defaults to the title in the title frame.",
        ] = None,
        artist: Annotated[
            Optional[str],
            "Artist next to the song name. Defaults to the composer in the title frame.",
        ] = None,
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        for row in rows:
            if (
                not isinstance(row, dict)
                or not str(row.get("section") or "").strip()
            ):
                raise ToolError(f"Every row needs a section name: {row!r}")

        def edit(score: ScoreFile):
            """Write the song structure page into the score.

            Args:
                score (ScoreFile): The score.

            Returns:
                outcome (Tuple[bool, Dict]): True, and the report.
            """
            return True, set_structure_page(score, heading, rows, song, artist)

        return await edit_file(score_path, edit)

    @mcp.tool(
        description=(
            "Bring back the version of the open score saved before an apply_measure_repeats edit (the newest backup "
            "by default) and reload it in MuseScore. The current version is backed up first."
        ),
        tags={"structure"},
    )
    async def restore_backup(
        backup: Annotated[
            Optional[str],
            "Backup file to restore. Defaults to the newest backup of this score.",
        ] = None,
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        path = await open_score_path(client, score_path)
        if backup:
            source = Path(backup).expanduser()
            if not source.is_file():
                raise ToolError(f"Backup not found: {source}")
            if source.suffix.lower() != path.suffix.lower():
                raise ToolError(
                    f"{source.name} is not a {path.suffix} file: open it in MuseScore with File > Open"
                )
        else:
            backups = list_backups(path)
            if not backups:
                raise ToolError(f"No backups of {path.name} found")
            source = backups[0]

        if read_score_id(source) != read_score_id(path):
            raise ToolError(
                f"{source.name} is not a backup of {path.name}; its score identity does not match"
            )
        if score_shape(source) != score_shape(path):
            raise ToolError(
                f"{source.name} is not a backup of {path.name}; its score shape does not match"
            )

        current = backup_score(path)
        shutil.copy2(source, path)
        return {
            "file": str(path),
            "restored": str(source),
            "previous_version_backup": str(current),
            **(await reopen(path)),
        }

    @mcp.tool(
        description=(
            "Add a breath mark or caesura after a chord in a bar (breath, caesura, caesura_short, caesura_curved). "
            "Writes into the score file and reloads it in MuseScore (undo with restore_backup)."
        ),
        tags={"notation"},
    )
    async def add_breath_mark(
        measure: Annotated[
            Optional[Bar],
            f"Bar, {BAR_HELP}. Defaults to the cursor's current bar.",
        ] = None,
        kind: Annotated[
            Literal["breath", "caesura", "caesura_short", "caesura_curved"],
            "Breath mark kind",
        ] = "breath",
        staff: Annotated[Optional[int], "Staff (0-based; defaults to cursor staff)"] = None,
        chord_index: Annotated[int, "0-based chord/rest index in the bar (-1 for last)"] = 0,
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        bars = await bar_numbers(client)
        if measure is None or staff is None:
            cursor = await client.request("getCursorInfo")
            pos = int(cursor.get("measure") or 1) if measure is None else bars.position(measure)
            target_staff = int(cursor.get("staff") or 0) if staff is None else staff
        else:
            pos = bars.position(measure)
            target_staff = staff

        def edit(score: ScoreFile):
            return add_breath_mark_xml(score, pos, target_staff, kind, chord_index)

        return await edit_file(score_path, edit, bars)

    @mcp.tool(
        description=(
            "Add a glissando (straight or wavy) from a chord in a bar to the next chord. "
            "Writes into the score file and reloads it in MuseScore (undo with restore_backup)."
        ),
        tags={"notation"},
    )
    async def add_glissando(
        measure: Annotated[
            Optional[Bar],
            f"Bar, {BAR_HELP}. Defaults to the cursor's current bar.",
        ] = None,
        kind: Annotated[Literal["straight", "wavy"], "Glissando kind"] = "straight",
        staff: Annotated[Optional[int], "Staff (0-based; defaults to cursor staff)"] = None,
        chord_index: Annotated[int, "0-based chord index in the bar (-1 for last)"] = 0,
        text: Annotated[str, "Glissando label (e.g. 'gliss.')"] = "gliss.",
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        bars = await bar_numbers(client)
        if measure is None or staff is None:
            cursor = await client.request("getCursorInfo")
            pos = int(cursor.get("measure") or 1) if measure is None else bars.position(measure)
            target_staff = int(cursor.get("staff") or 0) if staff is None else staff
        else:
            pos = bars.position(measure)
            target_staff = staff

        def edit(score: ScoreFile):
            return add_glissando_xml(score, pos, target_staff, kind, chord_index, text)

        return await edit_file(score_path, edit, bars)

    @mcp.tool(
        description=(
            "Mute or unmute a staff's playback in the score file (mixer track and channel) "
            "and reload it in MuseScore (undo with restore_backup)."
        ),
        tags={"staff"},
    )
    async def set_staff_mute(
        staff: Annotated[int, "Staff number (0-based)"],
        mute: Annotated[bool, "True to mute, False to unmute"],
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        def edit(score: ScoreFile):
            return set_staff_mute_xml(score, staff, mute)

        return await edit_file(score_path, edit)

    @mcp.tool(
        description=(
            "Change the instrument ID (and optional MIDI program 0-127) of a staff's part in the score file "
            "and reload it in MuseScore (undo with restore_backup)."
        ),
        tags={"staff"},
    )
    async def set_instrument_sound(
        staff: Annotated[int, "Staff number (0-based)"],
        instrument_id: Annotated[str, "ID of the new instrument sound (e.g. 'strings.violin')"],
        program: Annotated[Optional[int], "Optional General MIDI program number (0-127)"] = None,
        score_path: Annotated[
            Optional[str],
            "Path of the score file. Defaults to the file of the score open in MuseScore.",
        ] = None,
    ):
        def edit(score: ScoreFile):
            return set_instrument_sound_xml(score, staff, instrument_id, program)

        return await edit_file(score_path, edit)

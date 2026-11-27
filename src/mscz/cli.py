"""Run MuseScore's command line, to turn MusicXML into a .mscz without the GUI.

The plugin API cannot save a score under a new name. A MusicXML export can be
written by the plugin though, and MuseScore's own converter (``mscore -o
out.mscz in.mxl``) turns it into a score file, headlessly, even while the GUI
instance is running.
"""

import glob
import os
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path
from typing import List, Optional, Union

from fastmcp.exceptions import ToolError

CLI_MISSING = (
    "MuseScore's command line was not found, so the new score cannot be written to a file. Set the "
    "MUSESCORE_BIN environment variable to the MuseScore executable, or save the score once in MuseScore "
    "with File > Save and run this tool again."
)


def _platform_candidates() -> List[str]:
    """List the places MuseScore 4's executable usually lives.

    Returns:
        candidates (List[str]): Executable paths and PATH names, most likely
            first; they may not exist.
    """
    candidates: List[str] = []
    if sys.platform == "darwin":
        for base in ("/Applications", os.path.expanduser("~/Applications")):
            candidates.append(f"{base}/MuseScore 4.app/Contents/MacOS/mscore")
    elif sys.platform.startswith("win"):
        for var in ("ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"):
            if os.environ.get(var):
                candidates.append(
                    str(
                        Path(os.environ[var])
                        / "MuseScore 4"
                        / "bin"
                        / "MuseScore4.exe"
                    )
                )
    else:
        candidates += sorted(
            glob.glob(os.path.expanduser("~/.local/bin/MuseScore*.AppImage"))
        )
    candidates += [
        shutil.which(name) or ""
        for name in (
            "mscore",
            "musescore4",
            "musescore",
            "mscore4",
            "mscore4portable",
            "MuseScore4",
        )
    ]
    return candidates


def find_musescore_cli() -> Optional[str]:
    """Find the MuseScore executable that can convert scores.

    Looks at $MUSESCORE_BIN (the value "none" means no MuseScore, even if one
    is installed), then the platform's usual install locations, then the PATH.

    Returns:
        binary (Optional[str]): The path of the first executable found, or None.
    """
    configured = os.environ.get("MUSESCORE_BIN", "")
    if configured == "none":
        return None
    candidates = [configured] + _platform_candidates()
    return next(
        (c for c in candidates if c and os.access(c, os.X_OK)),
        None,
    )


def convert_to_mscz(
    src: Union[str, Path], dst: Union[str, Path], timeout: float = 120
) -> Path:
    """Convert a score file with MuseScore's command line.

    The converter's exit code and logs are unreliable (it prints unrelated
    network errors), so success means that `dst` exists and is a readable zip
    (or, for .mscx, a non-empty file).

    Args:
        src (Union[str, Path]): The input score, e.g. a .mxl or .musicxml file.
        dst (Union[str, Path]): The output score; its suffix picks the format.
        timeout (float): Seconds to wait for MuseScore.

    Returns:
        dst (Path): The written file.

    Raises:
        ToolError: If MuseScore's command line is not found, times out, fails
            to start, or does not write a valid file.
    """
    cli = find_musescore_cli()
    if cli is None:
        raise ToolError(CLI_MISSING)
    src, dst = Path(src), Path(dst)
    try:
        completed = subprocess.run(
            [cli, "-o", str(dst), str(src)],
            capture_output=True,
            text=True,
            timeout=timeout,
            stdin=subprocess.DEVNULL,
        )
    except subprocess.TimeoutExpired:
        raise ToolError(
            f"MuseScore's converter did not finish within {timeout:g} seconds; nothing was written."
        )
    except OSError as e:
        raise ToolError(f"Could not run MuseScore's command line {cli}: {e}")
    valid = dst.is_file() and dst.stat().st_size > 0
    if valid and dst.suffix.lower() == ".mscz":
        valid = zipfile.is_zipfile(dst)
    if not valid:
        detail = (completed.stderr or completed.stdout or "").strip()
        raise ToolError(
            f"MuseScore's converter did not write a valid {dst.suffix} file (exit code {completed.returncode})"
            + (f": {detail[-300:]}" if detail else "")
        )
    return dst

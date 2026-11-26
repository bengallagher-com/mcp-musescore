"""Edit an instrument's transposition in a MuseScore XML score."""

import xml.etree.ElementTree as ET
from typing import Dict

from .score_file import ScoreFile, ScoreFileError


def _part_for_staff(score: ScoreFile, staff: int) -> ET.Element:
    """Return the Part that owns a zero-based body staff index."""
    if not isinstance(staff, int) or isinstance(staff, bool):
        raise ScoreFileError("staff must be an integer")
    staves = score.staves()
    if not 0 <= staff < len(staves):
        raise ScoreFileError(f"Staff {staff} does not exist")

    offset = 0
    owners = []
    for part in score.score.findall("Part"):
        count = max(len(part.findall("Staff")), 1)
        if offset <= staff < offset + count:
            owners.append(part)
        offset += count
    if len(owners) != 1:
        raise ScoreFileError(
            f"Could not identify exactly one Part for staff {staff}"
        )
    return owners[0]


def _text(element: ET.Element, tag: str) -> str:
    """Return a child value without turning a missing value into None."""
    return element.findtext(tag) or ""


def _identity(instrument: ET.Element) -> Dict[str, str]:
    """Return stable and human-readable identity fields for an Instrument."""
    return {
        "instrument_id": _text(instrument, "instrumentId"),
        "long_name": _text(instrument, "longName"),
        "short_name": _text(instrument, "shortName"),
        "track_name": _text(instrument, "trackName"),
    }


def set_instrument_transposition(
    score: ScoreFile,
    staff: int,
    instrument_id: str,
    transpose_diatonic: int,
    transpose_chromatic: int,
    instrument_name: str = "",
) -> tuple[bool, Dict]:
    """Set transposition on the Part/Instrument owning ``staff``.

    The score is changed in place. Missing transpose fields are created because
    MuseScore omits zero-valued fields in some files; their creation is called
    out in ``warnings`` so this normalization is never hidden from the caller.
    """
    if not instrument_id.strip():
        raise ScoreFileError("instrument_id is required for identity validation")
    if not isinstance(transpose_diatonic, int) or isinstance(
        transpose_diatonic, bool
    ):
        raise ScoreFileError("transpose_diatonic must be an integer")
    if not isinstance(transpose_chromatic, int) or isinstance(
        transpose_chromatic, bool
    ):
        raise ScoreFileError("transpose_chromatic must be an integer")

    part = _part_for_staff(score, staff)
    instruments = part.findall("Instrument")
    if len(instruments) != 1:
        raise ScoreFileError(
            f"Part {part.get('id', '?')} for staff {staff} has "
            f"{len(instruments)} Instrument elements; refusing an ambiguous edit"
        )
    instrument = instruments[0]
    before_identity = _identity(instrument)
    if before_identity["instrument_id"] != instrument_id:
        raise ScoreFileError(
            f"Staff {staff} is {before_identity['instrument_id'] or 'missing an instrument ID'}, "
            f"not {instrument_id}; nothing was changed"
        )
    if instrument_name and instrument_name not in {
        before_identity["long_name"],
        before_identity["short_name"],
        before_identity["track_name"],
    }:
        raise ScoreFileError(
            f"Staff {staff} instrument name does not match {instrument_name!r}; "
            "nothing was changed"
        )

    requested = {
        "transposeDiatonic": str(transpose_diatonic),
        "transposeChromatic": str(transpose_chromatic),
    }
    before = {key: _text(instrument, key) for key in requested}
    warnings = []
    for tag, value in requested.items():
        element = instrument.find(tag)
        if element is None:
            element = ET.SubElement(instrument, tag)
            warnings.append(f"Created missing {tag} field")
        element.text = value

    changed = before != requested
    return changed, {
        "staff": staff,
        "part_id": part.get("id", ""),
        "instrument": before_identity,
        "before": {
            "transpose_diatonic": before["transposeDiatonic"],
            "transpose_chromatic": before["transposeChromatic"],
        },
        "after": {
            "transpose_diatonic": requested["transposeDiatonic"],
            "transpose_chromatic": requested["transposeChromatic"],
        },
        "warnings": warnings,
    }

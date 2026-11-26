"""Edit human-readable staff and part names in a MuseScore score file."""

import xml.etree.ElementTree as ET
from typing import Dict, Optional

from .score_file import ScoreFile, ScoreFileError


def set_staff_metadata(
    score: ScoreFile,
    staff: int,
    part_name: Optional[str] = None,
    short_name: Optional[str] = None,
    track_name: Optional[str] = None,
) -> tuple[bool, Dict]:
    """Set selected name fields on the Part owning ``staff``."""
    if not isinstance(staff, int) or isinstance(staff, bool):
        raise ScoreFileError("staff must be an integer")
    if not 0 <= staff < len(score.staves()):
        raise ScoreFileError(f"Staff {staff} does not exist")
    if part_name is None and short_name is None and track_name is None:
        raise ScoreFileError("At least one staff name must be provided")

    offset = 0
    owner = None
    for part in score.score.findall("Part"):
        count = max(len(part.findall("Staff")), 1)
        if offset <= staff < offset + count:
            owner = part
            break
        offset += count
    if owner is None:
        raise ScoreFileError(f"Could not identify the Part for staff {staff}")

    instrument = owner.find("Instrument")
    if instrument is None:
        raise ScoreFileError(f"Part for staff {staff} has no Instrument")
    values = {"longName": part_name, "shortName": short_name, "trackName": track_name}
    before = {key: instrument.findtext(key) or "" for key in values}
    for key, value in values.items():
        if value is None:
            continue
        element = instrument.find(key)
        if element is None:
            element = ET.SubElement(instrument, key)
        element.text = value
    after = {key: instrument.findtext(key) or "" for key in values}
    return before != after, {"staff": staff, "before": before, "after": after}

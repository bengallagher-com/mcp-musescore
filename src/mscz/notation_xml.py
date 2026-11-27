"""XML-level notation and playback edits for MuseScore score files.

Used for MuseScore 4.7 features that the live QML Cursor API cannot safely
mutate directly: breath marks, glissandos, staff playback mute, and
instrument sound/program changes.
"""

from fractions import Fraction
import json
import xml.etree.ElementTree as ET
from typing import Dict, Optional, Tuple

from .score_file import ScoreFile, ScoreFileError

BREATH_SYMBOLS = {
    "breath": ("breathMarkComma", "1"),
    "caesura": ("caesura", "2"),
    "caesura_short": ("caesuraShort", "1"),
    "caesura_curved": ("caesuraCurved", "2"),
}

DURATION_FRACTIONS = {
    "long": Fraction(4, 1),
    "breve": Fraction(2, 1),
    "whole": Fraction(1, 1),
    "half": Fraction(1, 2),
    "quarter": Fraction(1, 4),
    "eighth": Fraction(1, 8),
    "16th": Fraction(1, 16),
    "32nd": Fraction(1, 32),
    "64th": Fraction(1, 64),
    "128th": Fraction(1, 128),
}


def _part_for_staff(score: ScoreFile, staff: int) -> ET.Element:
    if not isinstance(staff, int) or isinstance(staff, bool):
        raise ScoreFileError("staff must be an integer")
    if not 0 <= staff < len(score.staves()):
        raise ScoreFileError(f"Staff {staff} does not exist")
    offset = 0
    for part in score.score.findall("Part"):
        count = max(len(part.findall("Staff")), 1)
        if offset <= staff < offset + count:
            return part
        offset += count
    raise ScoreFileError(f"Could not identify the Part for staff {staff}")


def _measure_for(score: ScoreFile, staff: int, measure: int) -> ET.Element:
    staves = score.staves()
    if not 0 <= staff < len(staves):
        raise ScoreFileError(f"Staff {staff} does not exist")
    measures = staves[staff].findall("Measure")
    if not 1 <= measure <= len(measures):
        raise ScoreFileError(
            f"Measure {measure} out of range (score has {len(measures)} measures)"
        )
    return measures[measure - 1]


def _chord_duration(chord: ET.Element) -> Fraction:
    dur_type = chord.findtext("durationType") or "quarter"
    base = DURATION_FRACTIONS.get(dur_type, Fraction(1, 4))
    dots = int(chord.findtext("dots") or "0")
    total = base
    add = base / 2
    for _ in range(dots):
        total += add
        add /= 2
    return total


def add_breath_mark_xml(
    score: ScoreFile,
    measure: int,
    staff: int = 0,
    kind: str = "breath",
    chord_index: int = 0,
) -> Tuple[bool, Dict]:
    """Insert a MuseScore <Breath> element after a chord in ``measure``."""
    if kind not in BREATH_SYMBOLS:
        raise ScoreFileError(
            f"Unknown breath mark kind {kind!r}; use one of {', '.join(sorted(BREATH_SYMBOLS))}"
        )
    symbol, pause = BREATH_SYMBOLS[kind]
    m_el = _measure_for(score, staff, measure)
    voice = m_el.find("voice")
    if voice is None:
        raise ScoreFileError(f"Measure {measure} on staff {staff} has no voice")

    children = list(voice)
    chord_positions = [i for i, el in enumerate(children) if el.tag in ("Chord", "Rest")]
    if not chord_positions:
        raise ScoreFileError(f"Measure {measure} on staff {staff} has no chords or rests")
    idx = chord_index if chord_index >= 0 else len(chord_positions) + chord_index
    if not 0 <= idx < len(chord_positions):
        raise ScoreFileError(
            f"chord_index {chord_index} out of range (measure {measure} has {len(chord_positions)} events)"
        )

    insert_at = chord_positions[idx] + 1
    breath = ET.Element("Breath")
    ET.SubElement(breath, "symbol").text = symbol
    ET.SubElement(breath, "pause").text = pause
    voice.insert(insert_at, breath)
    return True, {
        "measure": measure,
        "staff": staff,
        "kind": kind,
        "symbol": symbol,
        "chord_index": idx,
    }


def add_glissando_xml(
    score: ScoreFile,
    measure: int,
    staff: int = 0,
    kind: str = "straight",
    chord_index: int = 0,
    text: str = "gliss.",
) -> Tuple[bool, Dict]:
    """Insert a MuseScore Glissando spanner between consecutive chords."""
    if kind not in ("straight", "wavy"):
        raise ScoreFileError("Glissando kind must be 'straight' or 'wavy'")
    staves = score.staves()
    if not 0 <= staff < len(staves):
        raise ScoreFileError(f"Staff {staff} does not exist")
    measures = staves[staff].findall("Measure")
    if not 1 <= measure <= len(measures):
        raise ScoreFileError(
            f"Measure {measure} out of range (score has {len(measures)} measures)"
        )

    m1 = measures[measure - 1]
    v1 = m1.find("voice")
    if v1 is None:
        raise ScoreFileError(f"Measure {measure} on staff {staff} has no voice")
    chords1 = [el for el in v1 if el.tag == "Chord"]
    if not chords1:
        raise ScoreFileError(f"Measure {measure} on staff {staff} has no chords")
    idx = chord_index if chord_index >= 0 else len(chords1) + chord_index
    if not 0 <= idx < len(chords1):
        raise ScoreFileError(
            f"chord_index {chord_index} out of range (measure {measure} has {len(chords1)} chords)"
        )

    start_chord = chords1[idx]
    start_note = start_chord.find("Note")
    if start_note is None:
        raise ScoreFileError("Start chord has no Note element")

    # Find destination chord in the same measure or the next measure
    next_measure_delta = 0
    if idx + 1 < len(chords1):
        end_chord = chords1[idx + 1]
        frac = _chord_duration(start_chord)
    else:
        if measure >= len(measures):
            raise ScoreFileError("Glissando requires a following chord")
        v2 = measures[measure].find("voice")
        chords2 = [el for el in v2 if el.tag == "Chord"] if v2 is not None else []
        if not chords2:
            raise ScoreFileError(
                f"Measure {measure + 1} on staff {staff} has no chord to glissando into"
            )
        end_chord = chords2[0]
        next_measure_delta = 1
        frac = Fraction(0, 1)

    end_note = end_chord.find("Note")
    if end_note is None:
        raise ScoreFileError("Destination chord has no Note element")

    # Start spanner on start_note
    sp_start = ET.SubElement(start_note, "Spanner", {"type": "Glissando"})
    gliss = ET.SubElement(sp_start, "Glissando")
    if text:
        ET.SubElement(gliss, "text").text = text
    if kind == "wavy":
        ET.SubElement(gliss, "subtype").text = "1"
    ET.SubElement(gliss, "diagonal").text = "1"
    nxt = ET.SubElement(sp_start, "next")
    loc_next = ET.SubElement(nxt, "location")
    if next_measure_delta:
        ET.SubElement(loc_next, "measures").text = str(next_measure_delta)
        ET.SubElement(loc_next, "fractions").text = f"-{_chord_duration(start_chord).numerator}/{_chord_duration(start_chord).denominator}"
    else:
        ET.SubElement(loc_next, "fractions").text = f"{frac.numerator}/{frac.denominator}"

    # End spanner on end_note
    sp_end = ET.SubElement(end_note, "Spanner", {"type": "Glissando"})
    prv = ET.SubElement(sp_end, "prev")
    loc_prev = ET.SubElement(prv, "location")
    if next_measure_delta:
        ET.SubElement(loc_prev, "measures").text = f"-{next_measure_delta}"
        ET.SubElement(loc_prev, "fractions").text = f"{_chord_duration(start_chord).numerator}/{_chord_duration(start_chord).denominator}"
    else:
        ET.SubElement(loc_prev, "fractions").text = f"-{frac.numerator}/{frac.denominator}"

    return True, {
        "measure": measure,
        "staff": staff,
        "kind": kind,
        "chord_index": idx,
        "text": text,
    }


def set_staff_mute_xml(
    score: ScoreFile, staff: int, mute: bool
) -> Tuple[bool, Dict]:
    """Set or clear playback mute on the Part owning ``staff``.

    Updates both ``audiosettings.json`` (MuseScore 4 mixer state, when present in
    a ``.mscz`` archive) and ``<Channel><mute>`` in ``.mscx``.
    """
    owner = _part_for_staff(score, staff)
    part_id = owner.get("id")
    instrument = owner.find("Instrument")
    if instrument is None:
        instrument = ET.SubElement(owner, "Instrument")
    channels = instrument.findall("Channel")
    if not channels:
        channels = [ET.SubElement(instrument, "Channel")]

    changed = False
    for ch in channels:
        existing = ch.find("mute")
        was_muted = existing is not None and (existing.text or "").strip() == "1"
        if mute and not was_muted:
            if existing is None:
                existing = ET.SubElement(ch, "mute")
            existing.text = "1"
            changed = True
        elif not mute and existing is not None:
            ch.remove(existing)
            changed = True

    audio_raw = score.read_entry("audiosettings.json")
    audio_updated = False
    if audio_raw is not None:
        audio = json.loads(audio_raw.decode("utf-8"))
        tracks = audio.get("tracks") or []
        for track in tracks:
            if part_id is not None and str(track.get("partId")) == str(part_id):
                # MuseScore 4.7+ stores mixer mute in track.soloMuteState.mute;
                # older MuseScore 4.x files store it in track.out.muted.
                if "soloMuteState" in track and isinstance(track["soloMuteState"], dict):
                    sms = track["soloMuteState"]
                    if bool(sms.get("mute", False)) != bool(mute):
                        sms["mute"] = bool(mute)
                        changed = True
                out = track.setdefault("out", {})
                if "muted" in out or "soloMuteState" not in track:
                    if bool(out.get("muted", False)) != bool(mute):
                        out["muted"] = bool(mute)
                        changed = True
                audio_updated = True
        if audio_updated:
            score.write_entry(
                "audiosettings.json",
                json.dumps(audio, indent=4).encode("utf-8"),
            )

    return changed, {
        "staff": staff,
        "part_id": part_id,
        "mute": bool(mute),
        "channels": len(channels),
        "audiosettings_updated": audio_updated,
    }


def set_instrument_sound_xml(
    score: ScoreFile,
    staff: int,
    instrument_id: str,
    program: Optional[int] = None,
) -> Tuple[bool, Dict]:
    """Update the instrumentId (and optional MIDI program) on the Part owning ``staff``."""
    if not instrument_id or not instrument_id.strip():
        raise ScoreFileError("instrument_id must be a non-empty string")
    owner = _part_for_staff(score, staff)
    instrument = owner.find("Instrument")
    if instrument is None:
        instrument = ET.SubElement(owner, "Instrument")

    id_el = instrument.find("instrumentId")
    before_id = (id_el.text or "").strip() if id_el is not None else ""
    changed = False
    if before_id != instrument_id:
        if id_el is None:
            id_el = ET.SubElement(instrument, "instrumentId")
        id_el.text = instrument_id
        changed = True

    before_program = None
    if program is not None:
        if not 0 <= program <= 127:
            raise ScoreFileError("MIDI program must be between 0 and 127")
        ch = instrument.find("Channel")
        if ch is None:
            ch = ET.SubElement(instrument, "Channel")
        prog_el = ch.find("program")
        if prog_el is not None:
            before_program = prog_el.get("value")
        else:
            prog_el = ET.SubElement(ch, "program")
        if prog_el.get("value") != str(program):
            prog_el.set("value", str(program))
            changed = True

    return changed, {
        "staff": staff,
        "before_instrument_id": before_id,
        "instrument_id": instrument_id,
        "before_program": before_program,
        "program": program,
    }

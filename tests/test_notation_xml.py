"""Unit tests for XML-level notation and playback helpers (src/mscz/notation_xml.py)."""

import json
import shutil
import zipfile
from pathlib import Path

import pytest

from src.mscz.notation_xml import (
    add_breath_mark_xml,
    add_glissando_xml,
    set_instrument_sound_xml,
    set_staff_mute_xml,
)
from src.mscz.score_file import ScoreFile, ScoreFileError

JAZZ = (
    Path(__file__).resolve().parent.parent
    / "examples"
    / "jazz piano"
    / "Jazz Piano.mscz"
)


def _minimal_score(tmp_path: Path) -> Path:
    xml = (
        '<?xml version="1.0" encoding="UTF-8"?><museScore version="4.70"><Score>'
        '<Part id="1"><Staff id="1"/><trackName>Piano</trackName></Part>'
        '<Staff id="1">'
        "<Measure><voice>"
        "<TimeSig><sigN>4</sigN><sigD>4</sigD></TimeSig>"
        "<Chord><durationType>half</durationType><Note><pitch>60</pitch><tpc>14</tpc></Note></Chord>"
        "<Chord><durationType>quarter</durationType><dots>1</dots><Note><pitch>64</pitch><tpc>18</tpc></Note></Chord>"
        "<Chord><durationType>eighth</durationType><Note><pitch>67</pitch><tpc>15</tpc></Note></Chord>"
        "</voice></Measure>"
        "<Measure><voice>"
        "<Chord><durationType>whole</durationType><Note><pitch>72</pitch><tpc>14</tpc></Note></Chord>"
        "</voice></Measure>"
        "</Staff></Score></museScore>"
    )
    path = tmp_path / "mini.mscx"
    path.write_text(xml, encoding="utf-8")
    return path


def test_breath_mark_and_errors(tmp_path):
    sf = ScoreFile(_minimal_score(tmp_path))
    changed, rep = add_breath_mark_xml(sf, measure=1, staff=0, kind="caesura", chord_index=-1)
    assert changed and rep["symbol"] == "caesura" and rep["chord_index"] == 2
    assert sf.staves()[0].findall("Measure")[0].findtext("voice/Breath/symbol") == "caesura"

    with pytest.raises(ScoreFileError, match="Unknown breath mark kind"):
        add_breath_mark_xml(sf, measure=1, kind="invalid")
    with pytest.raises(ScoreFileError, match="Staff 5 does not exist"):
        add_breath_mark_xml(sf, measure=1, staff=5)
    with pytest.raises(ScoreFileError, match="Measure 9 out of range"):
        add_breath_mark_xml(sf, measure=9, staff=0)
    with pytest.raises(ScoreFileError, match="chord_index 99 out of range"):
        add_breath_mark_xml(sf, measure=1, staff=0, chord_index=99)


def test_glissando_same_measure_cross_measure_and_errors(tmp_path):
    sf = ScoreFile(_minimal_score(tmp_path))
    changed1, rep1 = add_glissando_xml(sf, measure=1, staff=0, kind="wavy", chord_index=0)
    assert changed1 and rep1["kind"] == "wavy"
    # Cross-measure glissando from last chord of bar 1 into bar 2
    changed2, rep2 = add_glissando_xml(sf, measure=1, staff=0, kind="straight", chord_index=-1, text="")
    assert changed2 and rep2["chord_index"] == 2
    m2 = sf.staves()[0].findall("Measure")[1]
    assert m2.findtext("voice/Chord/Note/Spanner/prev/location/measures") == "-1"

    with pytest.raises(ScoreFileError, match="Glissando kind"):
        add_glissando_xml(sf, measure=1, kind="zigzag")
    with pytest.raises(ScoreFileError, match="requires a following chord"):
        add_glissando_xml(sf, measure=2, chord_index=0)
    with pytest.raises(ScoreFileError, match="Staff 3 does not exist"):
        add_glissando_xml(sf, measure=1, staff=3)
    with pytest.raises(ScoreFileError, match="Measure 9 out of range"):
        add_glissando_xml(sf, measure=9)
    with pytest.raises(ScoreFileError, match="chord_index 99 out of range"):
        add_glissando_xml(sf, measure=1, chord_index=99)


def test_staff_mute_plain_mscx_and_mscz_audiosettings(tmp_path):
    # Plain .mscx without Instrument/audiosettings
    sf = ScoreFile(_minimal_score(tmp_path))
    c1, r1 = set_staff_mute_xml(sf, staff=0, mute=True)
    assert c1 and r1["mute"] is True and r1["audiosettings_updated"] is False
    c2, _ = set_staff_mute_xml(sf, staff=0, mute=True)
    assert c2 is False  # idempotent
    c3, _ = set_staff_mute_xml(sf, staff=0, mute=False)
    assert c3 is True
    c4, _ = set_staff_mute_xml(sf, staff=0, mute=False)
    assert c4 is False

    # Real .mscz with audiosettings.json
    copy = tmp_path / "jazz.mscz"
    shutil.copy(JAZZ, copy)
    sfz = ScoreFile(copy)
    cz1, rz1 = set_staff_mute_xml(sfz, staff=0, mute=True)
    assert cz1 and rz1["audiosettings_updated"] is True
    sfz.save()
    with zipfile.ZipFile(copy) as z:
        audio = json.loads(z.read("audiosettings.json"))
        track = next(t for t in audio["tracks"] if t["partId"] == "1")
        assert track["out"]["muted"] is True

    # MuseScore 4.7+ audiosettings.json format (soloMuteState.mute)
    sfz.write_entry(
        "audiosettings.json",
        json.dumps({"tracks": [{"partId": "1", "out": {}, "soloMuteState": {"mute": False, "solo": False}}]}).encode("utf-8"),
    )
    cz2, _ = set_staff_mute_xml(sfz, staff=0, mute=True)
    assert cz2 is True
    assert json.loads((sfz.read_entry("audiosettings.json") or b"{}").decode())["tracks"][0]["soloMuteState"]["mute"] is True
    cz3, _ = set_staff_mute_xml(sfz, staff=0, mute=False)
    assert cz3 is True
    assert json.loads((sfz.read_entry("audiosettings.json") or b"{}").decode())["tracks"][0]["soloMuteState"]["mute"] is False

    with pytest.raises(ScoreFileError, match="staff must be an integer"):
        set_staff_mute_xml(sf, staff=True, mute=True)  # type: ignore[arg-type]
    with pytest.raises(ScoreFileError, match="Staff 9 does not exist"):
        set_staff_mute_xml(sf, staff=9, mute=True)


def test_instrument_sound_and_errors(tmp_path):
    sf = ScoreFile(_minimal_score(tmp_path))
    c1, r1 = set_instrument_sound_xml(sf, staff=0, instrument_id="strings.violin", program=40)
    assert c1 and r1["instrument_id"] == "strings.violin" and r1["program"] == 40
    # Idempotent when unchanged
    c2, _ = set_instrument_sound_xml(sf, staff=0, instrument_id="strings.violin", program=40)
    assert c2 is False
    # Update program only
    c3, r3 = set_instrument_sound_xml(sf, staff=0, instrument_id="strings.violin", program=41)
    assert c3 and r3["before_program"] == "40" and r3["program"] == 41

    with pytest.raises(ScoreFileError, match="non-empty string"):
        set_instrument_sound_xml(sf, staff=0, instrument_id="   ")
    with pytest.raises(ScoreFileError, match="between 0 and 127"):
        set_instrument_sound_xml(sf, staff=0, instrument_id="strings.violin", program=200)

"""Tests for safe instrument transposition XML edits."""

import pytest

from src.mscz import ScoreFile, ScoreFileError, set_instrument_transposition


def score_file(tmp_path, parts):
    """Write a small XML score with the given Part fragments."""
    body = "".join(parts)
    path = tmp_path / "transpose.mscx"
    path.write_text(
        '<?xml version="1.0"?><museScore version="4.70"><Score>'
        f"{body}<Staff id=\"1\"/><Staff id=\"2\"/>"
        "</Score></museScore>"
    )
    return path


def part(part_id, instrument_id, name="Trumpet", transpose=""):
    fields = (
        f"<transposeDiatonic>{transpose}</transposeDiatonic>"
        f"<transposeChromatic>0</transposeChromatic>"
    )
    return (
        f'<Part id="{part_id}"><Staff id="{part_id}"/>'
        f"<trackName>{name}</trackName><Instrument><longName>{name}</longName>"
        f"<instrumentId>{instrument_id}</instrumentId>{fields}</Instrument></Part>"
    )


def test_sets_fields_on_the_part_owning_the_requested_staff(tmp_path):
    path = score_file(
        tmp_path,
        [part("1", "brass.trumpet", "Trumpet"), part("2", "keyboard.piano", "Piano")],
    )
    score = ScoreFile(path)

    changed, report = set_instrument_transposition(
        score, 1, "keyboard.piano", -1, -2, "Piano"
    )

    assert changed
    assert report["before"] == {
        "transpose_diatonic": "",
        "transpose_chromatic": "0",
    }
    assert report["after"] == {
        "transpose_diatonic": "-1",
        "transpose_chromatic": "-2",
    }
    assert report["warnings"] == []
    assert (
        score.score.findall("Part")[0].findtext(
            "Instrument/transposeDiatonic"
        )
        == ""
    )
    assert (
        score.score.findall("Part")[1].findtext(
            "Instrument/transposeDiatonic"
        )
        == "-1"
    )


def test_refuses_wrong_instrument_identity_without_mutating(tmp_path):
    path = score_file(tmp_path, [part("1", "brass.trumpet")])
    score = ScoreFile(path)

    with pytest.raises(ScoreFileError, match="not keyboard.piano"):
        set_instrument_transposition(score, 0, "keyboard.piano", 0, 0)
    diatonic = score.score.find("Part/Instrument/transposeDiatonic")
    assert diatonic is not None and diatonic.text is None


def test_existing_values_are_idempotent(tmp_path):
    path = score_file(tmp_path, [part("1", "brass.trumpet", transpose="-1")])
    score = ScoreFile(path)
    instrument = score.score.find("Part/Instrument")
    assert instrument is not None
    chromatic = instrument.find("transposeChromatic")
    assert chromatic is not None
    chromatic.text = "-2"

    changed, report = set_instrument_transposition(
        score, 0, "brass.trumpet", -1, -2
    )

    assert not changed
    assert report["warnings"] == []


def test_refuses_ambiguous_part_instrument(tmp_path):
    path = score_file(
        tmp_path,
        ['<Part id="1"><Staff id="1"/><Instrument/><Instrument/></Part>'],
    )
    score = ScoreFile(path)
    with pytest.raises(ScoreFileError, match="ambiguous"):
        set_instrument_transposition(score, 0, "brass.trumpet", 0, 0)

"""Edit MuseScore score files directly, for what the plugin API can't do."""

from .measure_repeats import apply_measure_repeats
from .score_file import ScoreFile, ScoreFileError
from .instrument_transposition import set_instrument_transposition
from .staff_metadata import set_staff_metadata

__all__ = [
    "ScoreFile",
    "ScoreFileError",
    "apply_measure_repeats",
    "set_instrument_transposition",
    "set_staff_metadata",
]

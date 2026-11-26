"""Shared score semantics for ticks, beats and measure lookup."""

from typing import Any, Dict, Iterable, Optional

WHOLE_NOTE_TICKS = 1920
DEFAULT_BEAT_TICKS = 480


def beat_ticks(measure: Optional[Dict[str, Any]]) -> int:
    """Return the tick length of the measure's notated beat."""
    if not measure:
        return DEFAULT_BEAT_TICKS
    signature = measure.get("timeSignature") or measure.get("timeSig")
    denominator = (
        signature.get("denominator")
        if isinstance(signature, dict)
        else measure.get("denominator")
    )
    if denominator:
        return WHOLE_NOTE_TICKS // denominator
    duration = measure.get("durationTicks")
    numerator = (
        signature.get("numerator")
        if isinstance(signature, dict)
        else measure.get("numerator")
    )
    if duration and numerator:
        return duration // numerator
    return DEFAULT_BEAT_TICKS


def beat_number(measure: Optional[Dict[str, Any]], tick: int) -> float:
    """Return the 1-based beat containing ``tick`` in ``measure``."""
    start = measure.get("startTick", 0) if measure else 0
    value = 1 + max(0, tick - start) / beat_ticks(measure)
    return round(value, 2)


def measure_at_tick(
    measures: Iterable[Dict[str, Any]], tick: int
) -> Optional[Dict[str, Any]]:
    """Return the last measure whose start tick is not after ``tick``."""
    current = None
    for measure in sorted(measures, key=lambda item: item.get("startTick", 0)):
        if measure.get("startTick", 0) > tick:
            break
        current = measure
    return current

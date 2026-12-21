"""Helpers for turning raw OCR text into numbers."""

from __future__ import annotations

import re
from typing import Tuple

_GOOGLE_FULL = re.compile(
    r"^(.*?)(?:(\d+)\s*hr(?:\s*(\d+)\s*min)?|(\d+)\s*min)\s*\(?\s*"
    r"((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)\s*km\)?.*$", re.IGNORECASE,
)
_GOOGLE_SMALL_1 = re.compile(r"^.*?(\d+).*min.*?(\d+\.?\d?).*km.*$")
_GOOGLE_SMALL_2 = re.compile(r"^(.*?)( \d+ )(.*?)min.*?(\d+\.?\d?).*km.*$")


def to_float(text: str) -> float:
    """Extract a float from ``text`` ignoring every non numeric character.

    >>> to_float("$12.50")
    12.5
    >>> to_float("n/a")
    0.0
    """
    cleaned = re.sub(r"[^0-9.]", "", text).strip()
    try:
        return float(cleaned)
    except ValueError:
        return 0.0


def to_int(text: str) -> int:
    """Extract an int from ``text`` ignoring every non digit character."""
    cleaned = re.sub(r"[^0-9]", "", text).strip()
    try:
        return int(cleaned)
    except ValueError:
        return 0


def search_google_info(map_info: str) -> Tuple[float, int]:
    """Parse ``"1hr 5 min (23.4 km)"`` style text into ``(km, minutes)``.

    Returns ``(0.0, 0)`` when the text does not match.
    """
    text = " ".join(map_info.split())
    text = _normalize_ocr_zero(text)
    match = _GOOGLE_FULL.match(text)
    if not match:
        return 0.0, 0
    if match.group(2):
        minutes = 60 * to_int(match.group(2)) + to_int(match.group(3) or "0")
    else:
        minutes = to_int(match.group(4))
    return to_float(match.group(5).replace(",", "")), minutes


def _normalize_ocr_zero(text: str) -> str:
    """Correct O/0 only in a minute count, including an isolated OCR ``O``."""
    text = re.sub(r"(?<=\d)[Oo](?=\s*min\b)", "0", text, flags=re.IGNORECASE)
    return re.sub(r"(\bhr\s+)[Oo](?=\s*min\b)", r"\g<1>0", text, flags=re.IGNORECASE)


def search_google_small(map_info: str) -> Tuple[float, int]:
    """Looser fallback of :func:`search_google_info` for noisy OCR output."""
    text = " ".join(map_info.split())
    text = _normalize_ocr_zero(text)
    duration = re.search(
        r"(?:(\d+)\s*hr(?:\s*(\d+)\s*min)?|(\d+)\s*min)\b", text, re.IGNORECASE,
    )
    distance = re.search(r"((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?)\s*km\b", text, re.IGNORECASE)
    if duration and distance:
        if duration.group(1):
            minutes = 60 * to_int(duration.group(1)) + to_int(duration.group(2) or "0")
        else:
            minutes = to_int(duration.group(3))
        return to_float(distance.group(1).replace(",", "")), minutes
    match = _GOOGLE_SMALL_1.match(text)
    if match:
        return to_float(match.group(2)), to_int(match.group(1))
    match = _GOOGLE_SMALL_2.match(text)
    if match:
        return to_float(match.group(4)), to_int(match.group(2))
    return 0.0, 0


def search_price(text: str, pattern: str, group: int) -> float:
    """Return the price captured by ``pattern`` (``group`` index) or ``0.0``.

    OCR frequently drops the decimal point (``"1250"`` instead of ``"12.50"``);
    in that case the last two digits are treated as cents.
    """
    match = re.match(pattern, text)
    if not match:
        return 0.0
    value = match.group(group)
    if "." not in value:
        value = value[:-2] + "." + value[-2:]
    return to_float(value)

"""Unit tests for geohash decoding and coarse distance (ADR-0008 geo signal).

Round-trip and distance behaviour, plus the untrusted-input contract: a geohash
reaches this module from a client form field and from a public dog document, so
nothing here may raise on garbage.
"""

from __future__ import annotations

import pytest

from app.pipeline.geo import decode_center, distance_km, encode

# Real coordinates, so the distances below are checkable against a map.
BENGALURU = (12.9716, 77.5946)
DELHI = (28.6139, 77.2090)


def test_encode_matches_known_geohashes() -> None:
    assert encode(*BENGALURU) == "tdr1v"
    assert encode(*DELHI) == "ttnfu"
    assert encode(0.0, 0.0) == "s0000"


def test_encode_precision_is_a_prefix_chain() -> None:
    full = encode(*BENGALURU, precision=8)
    assert full.startswith(encode(*BENGALURU, precision=5))


def test_decode_center_lands_inside_its_own_cell() -> None:
    center = decode_center(encode(*BENGALURU))
    assert center is not None
    latitude, longitude = center
    # A precision-5 cell is ~4.9 km x ~4.9 km, so the centre is within ~0.05 deg.
    assert latitude == pytest.approx(BENGALURU[0], abs=0.05)
    assert longitude == pytest.approx(BENGALURU[1], abs=0.05)


def test_distance_is_zero_for_the_same_cell() -> None:
    assert distance_km("tdr1v", "tdr1v") == 0.0


def test_distance_matches_reality_at_city_scale() -> None:
    # Bengaluru to Delhi is ~1740 km; cell granularity allows a few km of slack.
    assert distance_km("tdr1v", "ttnfu") == pytest.approx(1740, abs=10)


def test_distance_sees_through_a_prefix_boundary() -> None:
    """tdr1y and tdr4n share only three characters yet are ~4.9 km apart — the
    exact case the old shared-prefix proxy scored as unrelated."""
    distance = distance_km("tdr1y", "tdr4n")
    assert distance is not None
    assert distance < 6.0


def test_missing_or_malformed_input_is_none_never_an_exception() -> None:
    assert distance_km(None, "tdr1v") is None
    assert distance_km("tdr1v", None) is None
    assert distance_km("", "tdr1v") is None
    # 'a', 'i', 'l', 'o' are not in the geohash alphabet.
    assert distance_km("aioli", "tdr1v") is None
    assert distance_km("tdr1v", "../../etc/passwd") is None
    assert decode_center("!!!") is None
    assert decode_center("") is None

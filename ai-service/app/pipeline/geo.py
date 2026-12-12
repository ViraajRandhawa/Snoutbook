"""Geohash decoding + coarse proximity — the geo half of the soft signal (ADR-0008).

The service never sees or stores a coordinate. It receives geohashes: the dog's
``approxLocation.geohash`` (precision 5, ~4.9 km cell, public on the dog doc) and
the scanner's, sent with the scan and discarded after ranking
(docs/02-architecture/security.md § privacy commitments). Everything here works on
cell geometry, which is the whole point — the resolution *is* the privacy guarantee,
so there is no finer signal available to leak.

Replaces a shared-4-character-prefix adjacency proxy. That proxy was wrong in the
case that matters most: geohash cells that touch frequently disagree on their 4th
character, so two dogs a hundred metres apart across a cell boundary scored 0
("unrelated") while two dogs four kilometres apart inside one parent cell scored
0.5. Decoding both cells and measuring the real distance has no such seam.
"""

from __future__ import annotations

import math

_BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz"
_DECODE = {char: index for index, char in enumerate(_BASE32)}

EARTH_RADIUS_KM = 6371.0088


def encode(lat: float, lon: float, precision: int = 5) -> str:
    """Encode a coordinate as a geohash of ``precision`` characters.

    Present for tests, tooling, and the backfill script; the service itself only
    ever decodes — coordinates do not enter it.
    """
    lat_range = [-90.0, 90.0]
    lon_range = [-180.0, 180.0]
    chars: list[str] = []
    bits = 0
    bit_count = 0
    even = True

    # `>=` at the midpoint, not `>`: an exact boundary value belongs to the upper
    # cell by the geohash convention. Only reachable on exact boundaries — of
    # which (0, 0) is the one that turns up in practice, as the value a device
    # reports when it has no real fix — and it keeps this agreeing with every
    # other geohash implementation, including the app's (core/location/geohash.dart).
    while len(chars) < precision:
        if even:
            mid = (lon_range[0] + lon_range[1]) / 2
            if lon >= mid:
                bits = (bits << 1) | 1
                lon_range[0] = mid
            else:
                bits <<= 1
                lon_range[1] = mid
        else:
            mid = (lat_range[0] + lat_range[1]) / 2
            if lat >= mid:
                bits = (bits << 1) | 1
                lat_range[0] = mid
            else:
                bits <<= 1
                lat_range[1] = mid
        even = not even
        bit_count += 1
        if bit_count == 5:
            chars.append(_BASE32[bits])
            bits = 0
            bit_count = 0
    return "".join(chars)


def decode_center(geohash: str) -> tuple[float, float] | None:
    """Centre ``(lat, lon)`` of a geohash cell, or None if it isn't a geohash.

    Malformed input is a None, never an exception: the geohash arrives from a
    client form field and from a public dog document, and neither is trusted
    (Errors & Logging § inputs are never trusted).
    """
    if not geohash:
        return None

    lat_range = [-90.0, 90.0]
    lon_range = [-180.0, 180.0]
    even = True
    for char in geohash.lower():
        index = _DECODE.get(char)
        if index is None:
            return None
        for mask in (16, 8, 4, 2, 1):
            target = lon_range if even else lat_range
            mid = (target[0] + target[1]) / 2
            if index & mask:
                target[0] = mid
            else:
                target[1] = mid
            even = not even
    return (lat_range[0] + lat_range[1]) / 2, (lon_range[0] + lon_range[1]) / 2


def neighbourhood(geohash: str | None, precision: int = 5) -> list[str] | None:
    """The ``precision`` cell ``geohash`` lies in, then its neighbours (8, fewer
    at a pole). Anything finer than ``precision`` is dropped, anything coarser or
    malformed is None."""
    if not geohash or len(geohash) < precision:
        return None
    own = geohash[:precision].lower()
    center = decode_center(own)
    if center is None:
        return None
    lat, lon = center
    bits = 5 * precision
    dlat, dlon = 180.0 / 2 ** (bits // 2), 360.0 / 2 ** (bits - bits // 2)
    cells = [own]
    for row in (-1, 0, 1):
        for col in (-1, 0, 1):
            north = lat + row * dlat
            if not -90.0 < north < 90.0:
                continue
            east = (lon + col * dlon + 180.0) % 360.0 - 180.0
            cell = encode(north, east, precision)
            if cell not in cells:
                cells.append(cell)
    return cells


def distance_km(a: str | None, b: str | None) -> float | None:
    """Great-circle distance between two geohash cell centres, or None if either
    is missing or unparseable.

    Accurate only to the cell size (~4.9 km at precision 5) — by design.
    """
    if not a or not b:
        return None
    if a == b:
        return 0.0
    first, second = decode_center(a), decode_center(b)
    if first is None or second is None:
        return None

    lat1, lon1 = math.radians(first[0]), math.radians(first[1])
    lat2, lon2 = math.radians(second[0]), math.radians(second[1])
    dlat, dlon = lat2 - lat1, lon2 - lon1
    h = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * EARTH_RADIUS_KM * math.asin(min(1.0, math.sqrt(h)))

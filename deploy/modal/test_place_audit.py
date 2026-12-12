"""The round 8 place audit (place_audit.py, R11): pure plan, no Firebase."""

from __future__ import annotations

from place_audit import geohash_centre, km_between, plan

DELHI_PIN = "ttnft8wf"  # Lajpat Nagar, geohash-8
HAVELOCK = (11.97, 92.99)
LAJPAT = (28.5677, 77.2433)


def _geocoder(query: str):
    q = query.lower()
    if q.startswith("havelock"):
        return HAVELOCK
    if q.startswith("lajpat"):
        return LAJPAT
    return None


def test_geohash_centre_and_distance() -> None:
    lat, lon = geohash_centre(DELHI_PIN)
    assert abs(lat - LAJPAT[0]) < 0.01 and abs(lon - LAJPAT[1]) < 0.01
    assert 2000 < km_between(HAVELOCK, LAJPAT) < 3000


def test_tim_typed_on_havelock_pinned_in_delhi_is_listed() -> None:
    rows = plan(
        {
            "tim1": {"name": "Tim", "areaLabel": "Havelock Island", "city": "", "homeSource": "pin"},
            "lad1": {"name": "Laddu", "areaLabel": "Lajpat Nagar", "city": "Delhi"},
        },
        {"tim1": {"cell": DELHI_PIN}, "lad1": {"cell": DELHI_PIN}},
        _geocoder,
    )
    assert [r.name for r in rows] == ["Tim"]
    tim = rows[0]
    assert tim.typed_km is not None and tim.typed_km > 1500
    assert tim.why == "typed area far from pin"
    assert "| Tim | `tim1` | Havelock Island | - | pin | `ttnft8wf` |" in tim.row()


def test_the_area_cell_check_needs_no_geocoder() -> None:
    rows = plan(
        {"t": {"name": "Tim", "approxLocation": {"geohash": "w44hh"}}},  # ~Havelock
        {"t": {"cell": DELHI_PIN}},
        None,
    )
    assert [(r.name, r.why) for r in rows] == [("Tim", "area cell far from pin")]
    assert rows[0].typed_km is None


def test_named_dogs_are_listed_anyway_and_deleted_ones_never() -> None:
    rows = plan(
        {
            "a": {"name": "Tim", "areaLabel": "Lajpat Nagar", "city": "Delhi", "placeSource": "typed"},
            "b": {"name": "Gone", "areaLabel": "Havelock", "status": "deleted"},
            "c": {"name": "No pin", "areaLabel": "Havelock"},
        },
        {"a": {"cell": DELHI_PIN}, "b": {"cell": DELHI_PIN}},
        _geocoder,
        also=["tim"],
    )
    assert [(r.name, r.source, r.why) for r in rows] == [("Tim", "typed", "listed on request")]

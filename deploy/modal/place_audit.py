"""Round 8 place audit (R11, ADR-0047): dogs whose place disagrees with itself.

Tim was added from photos taken on Havelock Island while his person was home in
Delhi, so his pin went where the phone was. This lists every dog whose typed
area (``areaLabel`` + ``city``) geocodes more than 5 km from its map pin, or
whose coarse ``approxLocation`` cell is more than 5 km from the pin, as a
Markdown table for General to review (``notes/r8-place-audit.md``).

Read only: it never writes to Firestore. Fixes are made from the list, by hand
(Vortex's rule: General runs prod writes). The typed area is looked up on
OpenStreetMap's Nominatim, one request a second, the area words only::

    python place_audit.py --creds /run/secrets/firebase-sa.json --out audit.md
    python place_audit.py --creds ... --out audit.md --no-geocode
    python place_audit.py --creds ... --out audit.md --also Tim
"""

from __future__ import annotations

import argparse
import json
import math
import sys
import time
import urllib.parse
import urllib.request
from collections.abc import Callable, Iterable, Mapping
from dataclasses import dataclass
from typing import Any

#: Two places further apart than this disagree (ADR-0047's conflict distance).
CONFLICT_KM = 5.0

_BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz"

Point = tuple[float, float]
Geocoder = Callable[[str], "Point | None"]


def geohash_centre(cell: str) -> Point:
    """The centre (lat, lon) of a geohash cell."""
    lat, lon = [-90.0, 90.0], [-180.0, 180.0]
    even = True
    for ch in cell.lower():
        bits = _BASE32.index(ch)
        for shift in range(4, -1, -1):
            box = lon if even else lat
            mid = (box[0] + box[1]) / 2
            if bits >> shift & 1:
                box[0] = mid
            else:
                box[1] = mid
            even = not even
    return ((lat[0] + lat[1]) / 2, (lon[0] + lon[1]) / 2)


def km_between(a: Point, b: Point) -> float:
    """Great-circle distance in km."""
    la1, lo1, la2, lo2 = map(math.radians, (*a, *b))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 2 * 6371.0 * math.asin(min(1.0, math.sqrt(h)))


@dataclass(frozen=True)
class PlaceRow:
    dog_id: str
    name: str
    area: str
    city: str
    source: str
    pin: str | None
    typed_km: float | None  # typed area -> pin
    approx_km: float | None  # approxLocation cell -> pin

    @property
    def why(self) -> str:
        parts = []
        if self.typed_km is not None and self.typed_km > CONFLICT_KM:
            parts.append("typed area far from pin")
        if self.approx_km is not None and self.approx_km > CONFLICT_KM:
            parts.append("area cell far from pin")
        return ", ".join(parts) or "listed on request"

    def row(self) -> str:
        def km(v: float | None) -> str:
            return "-" if v is None else f"{v:,.1f}"

        def cell(s: str) -> str:
            return (s or "-").replace("|", "/")

        return (
            f"| {cell(self.name)} | `{self.dog_id[:6]}` | {cell(self.area)} | {cell(self.city)} "
            f"| {cell(self.source)} | `{self.pin or '-'}` | {km(self.typed_km)} | {km(self.approx_km)} "
            f"| {self.why} |"
        )


HEADER = (
    "| dog | id | area | city | source | pin | typed area → pin (km) | area cell → pin (km) | why |\n"
    "|---|---|---|---|---|---|---|---|---|"
)


def _str(d: Mapping[str, Any], key: str) -> str:
    v = d.get(key)
    return v.strip() if isinstance(v, str) else ""


def plan(
    dogs: Mapping[str, Mapping[str, Any]],
    pins: Mapping[str, Mapping[str, Any]],
    geocode: Geocoder | None,
    also: Iterable[str] = (),
) -> list[PlaceRow]:
    """Dogs whose places disagree by more than [CONFLICT_KM], plus any dog
    named in [also] (case ignored), sorted by name. Pure but for [geocode]."""
    wanted = {n.strip().lower() for n in also}
    rows = []
    for dog_id, d in dogs.items():
        if d.get("status") == "deleted":
            continue
        cell = pins.get(dog_id, {}).get("cell")
        pin = geohash_centre(cell) if isinstance(cell, str) and cell else None
        area, city = _str(d, "areaLabel"), _str(d, "city")
        typed_km = approx_km = None
        if pin is not None and geocode is not None and area:
            found = geocode(", ".join(p for p in (area, city) if p))
            if found is not None:
                typed_km = km_between(found, pin)
        approx = d.get("approxLocation")
        approx_cell = approx.get("geohash") if isinstance(approx, Mapping) else None
        if pin is not None and isinstance(approx_cell, str) and approx_cell:
            approx_km = km_between(geohash_centre(approx_cell), pin)
        far = any(v is not None and v > CONFLICT_KM for v in (typed_km, approx_km))
        name = _str(d, "name")
        if far or name.lower() in wanted:
            source = _str(d, "placeSource") or _str(d, "homeSource") or "(none)"
            rows.append(PlaceRow(dog_id, name, area, city, source, cell if pin else None, typed_km, approx_km))
    return sorted(rows, key=lambda r: (r.name.lower(), r.dog_id))


def nominatim() -> Geocoder:
    """OpenStreetMap's geocoder, at its one-request-a-second limit, cached."""
    cache: dict[str, Point | None] = {}
    last = [0.0]

    def find(query: str) -> Point | None:
        key = query.lower()
        if key in cache:
            return cache[key]
        wait = 1.1 - (time.monotonic() - last[0])
        if wait > 0:
            time.sleep(wait)
        url = "https://nominatim.openstreetmap.org/search?" + urllib.parse.urlencode(
            {"q": query, "format": "json", "limit": 1}
        )
        req = urllib.request.Request(url, headers={"User-Agent": "place-audit/1.0"})
        try:
            with urllib.request.urlopen(req, timeout=20) as r:
                hits = json.load(r)
        except Exception as e:  # one failed lookup must not stop the audit
            print(f"lookup failed for one area: {type(e).__name__}", file=sys.stderr)
            hits = []
        finally:
            last[0] = time.monotonic()
        point = (float(hits[0]["lat"]), float(hits[0]["lon"])) if hits else None
        cache[key] = point
        return point

    return find


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--creds", required=True, help="service account json path")
    ap.add_argument("--out", required=True, help="Markdown file to write")
    ap.add_argument("--no-geocode", action="store_true", help="only compare the area cell with the pin")
    ap.add_argument("--also", action="append", default=[], help="always list the dog with this name")
    a = ap.parse_args(argv)

    import firebase_admin
    from firebase_admin import credentials, firestore

    firebase_admin.initialize_app(credentials.Certificate(a.creds))
    db = firestore.client()
    dogs = {d.id: d.to_dict() or {} for d in db.collection("dogs").stream()}
    pins = {d.id: d.to_dict() or {} for d in db.collection("mapPins").stream()}
    rows = plan(dogs, pins, None if a.no_geocode else nominatim(), a.also)
    with open(a.out, "w", encoding="utf-8") as out:
        out.write("# Round 8 place audit (dry run, nothing written)\n\n")
        out.write(f"{len(dogs)} dogs, {len(pins)} pins; {len(rows)} listed. A place is listed when two of "
                  f"its clues are more than {CONFLICT_KM:g} km apart (ADR-0047).\n\n")
        out.write(HEADER + "\n")
        out.writelines(r.row() + "\n" for r in rows)
    print(f"DRY RUN, nothing written: {len(dogs)} dogs, {len(pins)} pins, {len(rows)} listed; see {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

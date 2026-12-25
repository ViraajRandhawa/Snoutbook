"""The made-up people and dogs the simulator run starts with.

Everything goes in the way the app does it: people through Auth, dogs through
the ai-service's upload and `register_dog`, each with its owner's own token.
The database is this runner's own and is gone with it.

Usage: world.py <state-dir>   (env from env.sh; writes <state-dir>/world.json)
"""

from __future__ import annotations

import base64
import io
import json
import os
import re
import secrets
import sys
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

from PIL import Image

API, AI = os.environ["SIM_API_URL"], os.environ["SIM_AI_URL"]
ANON, SERVICE = os.environ["SIM_PUBLISHABLE_KEY"], os.environ["SIM_SERVICE_ROLE_KEY"]
LAT, LON = 28.6293, 77.2335  # where run.py puts the phone: Bengali Market, New Delhi

# One person per test, so no test depends on what another one did.
PEOPLE = {
    "ravi": "Ravi",  # owns the dogs nearby; no test signs in as him
    "stays": "Tara",
    "scanner": "Meera",
    "picker": "Kabir",
    "keeper": "Leela",
    "killed": "Dev",
    "offline": "Nila",
    "updated": "Omar",
    "leaver": "Farah",
}
# Dogs people have before their test starts (ravi's are the site's six).
OWN = {"keeper": "Moti", "offline": "Kalu", "updated": "Sheru", "leaver": "Rani"}


def call(method: str, url: str, token: str, body: object = None, *, raw: bytes | None = None) -> object:
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("apikey", SERVICE if token == SERVICE else ANON)
    req.add_header("Authorization", f"Bearer {token}")
    req.add_header("Content-Type", "image/jpeg" if raw is not None else "application/json")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            out = r.read()
    except urllib.error.HTTPError as e:
        raise SystemExit(f"world: {method} {url.split('?')[0]} -> {e.code} {e.read()[:300]!r}") from e
    return json.loads(out) if out else None


def geohash(lat: float, lon: float, precision: int) -> str:
    chars, out, bits, n, even = "0123456789bcdefghjkmnpqrstuvwxyz", "", 0, 0, True
    la, lo = [-90.0, 90.0], [-180.0, 180.0]
    while len(out) < precision:
        span, v = (lo, lon) if even else (la, lat)
        mid = (span[0] + span[1]) / 2
        bits = bits * 2 + (v >= mid)
        span[0 if v >= mid else 1] = mid
        even, n = not even, n + 1
        if n == 5:
            out, bits, n = out + chars[bits], 0, 0
    return out


def jpeg(image: Image.Image, edge: int, quality: int = 80) -> bytes:
    image = image.convert("RGB")
    image.thumbnail((edge, edge))
    buf = io.BytesIO()
    image.save(buf, "JPEG", quality=quality)
    return buf.getvalue()


def site_dogs() -> list[dict]:
    src = open("app/integration_test/site_dogs.dart", encoding="utf-8").read()
    rx = re.compile(
        r"name: '([^']+)',\s+kind: '(\w+)'.*?area: '([^']+)',\s+"
        r"spot: \(dLat: (-?[\d.]+), dLon: (-?[\d.]+)\).*?jpeg: '([^']+)'",
        re.S,
    )
    return [
        {"name": n, "kind": k, "area": a, "at": (LAT + float(y), LON + float(x)), "jpeg": base64.b64decode(j)}
        for n, k, a, y, x, j in rx.findall(src)
    ]


def person(key: str) -> dict:
    name, email, password = PEOPLE[key], f"{key}@example.test", f"test-{secrets.token_hex(8)}"
    user = call("POST", f"{API}/auth/v1/admin/users", SERVICE, {
        "email": email, "password": password, "email_confirm": True, "user_metadata": {"display_name": name},
    })
    session = call("POST", f"{API}/auth/v1/token?grant_type=password", ANON, {"email": email, "password": password})
    token = session["access_token"]
    call("POST", f"{API}/rest/v1/profiles", token, {"id": user["id"], "display_name": name})
    call("POST", f"{API}/rest/v1/consents", token, {"user_id": user["id"]})
    call("POST", f"{API}/rest/v1/rpc/set_username", token, {"p_username": f"{name.lower()}_test"})
    return {"id": user["id"], "name": name, "email": email, "password": password, "token": token}


def dog(owner: dict, name: str, kind: str, area: str, at: tuple[float, float], photo: bytes) -> str:
    token, dog_id = owner["token"], secrets.token_hex(10)
    image = Image.open(io.BytesIO(photo))
    ids = [secrets.token_hex(10), secrets.token_hex(10)]
    for pid, im in zip(ids, (image, image.transpose(Image.Transpose.FLIP_LEFT_RIGHT)), strict=True):
        call("PUT", f"{AI}/v1/dogs/{dog_id}/photos/{pid}", token, raw=jpeg(im.copy(), 1280))
    hero = base64.b64encode(jpeg(image.copy(), 320, 70)).decode()
    thumb = base64.b64encode(jpeg(image.copy(), 96, 60)).decode()
    call("POST", f"{AI}/v1/images/check", token, {"images": [hero, thumb]})
    call("POST", f"{API}/rest/v1/rpc/register_dog", token, {
        "p_dog": {
            "id": dog_id, "name": name, "kind": kind, "sex": "unknown", "age_band": "adult",
            "ear_notch": "unsure", "collar": "unsure", "temperament_tags": ["friendly"],
            "area_label": area, "city": "New Delhi", "approx_geohash": geohash(*at, 5), "photo_base64": hero,
        },
        "p_photos": [{"id": i, "type": "body"} for i in ids],
        "p_pin": {"cell": geohash(*at, 8), "thumb": thumb},
    })
    for pid in ids:
        call("POST", f"{AI}/v1/dogs/{dog_id}/photos/{pid}/index", token, {"storagePath": ""})
    return dog_id


def main() -> None:
    with ThreadPoolExecutor(4) as pool:
        people = dict(zip(PEOPLE, pool.map(person, PEOPLE), strict=True))
    pictures = site_dogs()
    if len(pictures) != 6:
        raise SystemExit(f"world: read {len(pictures)} of the 6 dogs in site_dogs.dart")
    near = []
    for d in pictures:
        near.append(d["name"])
        dog(people["ravi"], d["name"], d["kind"], d["area"], d["at"], d["jpeg"])
    for i, (key, name) in enumerate(OWN.items()):
        # Far from the phone: these are never among a scan's nearby dogs.
        dog(people[key], name, "street", "Fort Kochi", (9.9658, 76.2421), pictures[i]["jpeg"])
    for p in people.values():
        del p["token"]
    with open(f"{sys.argv[1]}/world.json", "w") as f:
        json.dump({"people": people, "near": near, "own": OWN}, f)
    print(f"world: {len(people)} people, {len(near) + len(OWN)} dogs")


if __name__ == "__main__":
    main()

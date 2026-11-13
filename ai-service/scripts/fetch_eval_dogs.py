"""Download a real cross-photo dog-identity test set from Wikimedia Commons.

Why these dogs: recognition can only be tested with MULTIPLE photos of the SAME
individual — register on photo A, scan with an unseen photo B. Commons has
categories for individual named dogs, which is rare and exactly what we need.

The set is deliberately adversarial:
  * Champ / Major / Commander  — three German Shepherds (Biden's)
  * Bo / Sunny                 — two black Portuguese Water Dogs (Obama's)
  * Barney                     — Scottish Terrier
  * Buddy                      — chocolate Labrador (Clinton's)
  * Indian pariah dogs         — the actual target population, as distractors

Same-breed pairs are the hard case: if the embedder only encodes "breed + colour"
it will confuse Champ with Major, and we want to know that.

Photos naming more than one target dog are dropped — a two-dog frame would make
"which dog did it match" meaningless.
"""

from __future__ import annotations

import json
import re
import sys
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://commons.wikimedia.org/w/api.php"
UA = "Snoutbook-fieldtest/1.0 (recognition evaluation; contact: viraajrandhawa27@gmail.com)"
OUT = Path(sys.argv[1] if len(sys.argv) > 1 else "dogset")

# Individual dogs: folder -> (commons category, other-dog words that disqualify a file)
INDIVIDUALS = {
    "champ": ("Category:Champ (dog)", ["major", "commander", "bo ", "sunny"]),
    "major": ("Category:Major (dog)", ["champ", "commander", "bo ", "sunny"]),
    "commander": ("Category:Commander (dog)", ["champ", "major", "bo ", "sunny"]),
    "bo": ("Category:Bo (dog)", ["sunny", "champ", "major", "commander"]),
    "sunny": ("Category:Sunny (dog)", ["bo ", "champ", "major", "commander"]),
    "barney": ("Category:Barney (dog)", ["beazley", "spot", "sunny"]),
    "buddy": ("Category:Buddy (dog)", ["socks", "seamus"]),
}
# Distractor pool: many different individuals, the real target population.
DISTRACTORS = {"indie": "Category:Indian pariah dog"}

MAX_PER_DOG = 14
THUMB_WIDTH = 1280  # mirrors the app's normalize stage (1280px longest edge)


def api(params: dict) -> dict:
    q = {**params, "format": "json", "formatversion": "2"}
    url = f"{API}?{urllib.parse.urlencode(q)}"
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=60) as r:  # noqa: S310
        return json.loads(r.read())


def members(cat: str) -> list[str]:
    out = api(
        {
            "action": "query",
            "list": "categorymembers",
            "cmtitle": cat,
            "cmtype": "file",
            "cmlimit": "200",
        }
    )
    return [m["title"] for m in out.get("query", {}).get("categorymembers", [])]


def thumb_urls(titles: list[str]) -> dict[str, str]:
    """Resolve file titles to downscaled JPEG thumb URLs (batched ticket of 50)."""
    urls: dict[str, str] = {}
    for i in range(0, len(titles), 40):
        batch = titles[i : i + 40]
        out = api(
            {
                "action": "query",
                "titles": "|".join(batch),
                "prop": "imageinfo",
                "iiprop": "url|mime|size",
                "iiurlwidth": str(THUMB_WIDTH),
            }
        )
        for page in out.get("query", {}).get("pages", []):
            info = (page.get("imageinfo") or [{}])[0]
            mime = info.get("mime", "")
            if not mime.startswith("image/"):
                continue  # drop .ogg/.webm/.pdf
            url = info.get("thumburl") or info.get("url")
            if url:
                urls[page["title"]] = url
    return urls


def download(url: str, dest: Path) -> bool:
    try:
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=60) as r:  # noqa: S310
            data = r.read()
        if len(data) < 8000:  # too small to be a usable photo
            return False
        dest.write_bytes(data)
        return True
    except Exception as e:  # noqa: BLE001
        print(f"      ! {e}")
        return False


def slug(title: str) -> str:
    base = title.removeprefix("File:")
    base = re.sub(r"\.[A-Za-z0-9]+$", "", base)
    return re.sub(r"[^A-Za-z0-9]+", "_", base)[:70]


def harvest(folder: str, cat: str, exclude: list[str], limit: int) -> int:
    d = OUT / folder
    d.mkdir(parents=True, exist_ok=True)
    titles = members(cat)
    kept = []
    for t in titles:
        low = t.lower()
        if any(x in low for x in exclude):
            continue
        if not re.search(r"\.(jpe?g|png)$", low):
            continue
        kept.append(t)
    urls = thumb_urls(kept)
    n = 0
    for t in kept:
        if n >= limit:
            break
        url = urls.get(t)
        if not url:
            continue
        if download(url, d / f"{slug(t)}.jpg"):
            n += 1
    print(f"  {folder:12s} {n:3d} photos  (from {len(kept)} candidates in {cat})")
    return n


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    print(f"downloading to {OUT.resolve()}")
    total = 0
    for folder, (cat, excl) in INDIVIDUALS.items():
        total += harvest(folder, cat, excl, MAX_PER_DOG)
    for folder, cat in DISTRACTORS.items():
        total += harvest(folder, cat, [], 40)
    print(f"total {total} photos")

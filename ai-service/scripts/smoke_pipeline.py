"""Real-model pipeline smoke + mini bake-off harness (F-008/F-009/F-010).

Loads the actual detector / embedder / breed models, indexes a set of dog photos
in-memory (no Firebase), then re-scans each and checks it identifies itself top-1.
This is the runnable proof that the CV/search stack works end-to-end; the formal
`field-v1` bake-off (F010-T2, closes Q-003) is the same shape at scale on real
Indian street-dog photos — which is owner-supplied data this cannot fabricate.

    python scripts/smoke_pipeline.py                       # downloads a test dog
    python scripts/smoke_pipeline.py a.jpg b.jpg c.jpg     # your own photos
    python scripts/smoke_pipeline.py --embedder megadesc-t-v1  path/*.jpg

No notebooks (Coding Standards): experiments are argparse scripts.
"""

from __future__ import annotations

import argparse
import sys
import urllib.request
from pathlib import Path

from app.admin.store import InMemoryAdminStore
from app.config import Settings
from app.logging_config import setup_logging
from app.pipeline.base import canonical_storage_path
from app.pipeline.real import RealPipeline
from app.pipeline.registry import build_breed, build_detector, build_embedder
from app.search.index import VectorIndex

_DEFAULT_DOG_URL = "https://raw.githubusercontent.com/pytorch/hub/master/images/dog.jpg"


def _download(url: str, dest: Path) -> Path:
    request = urllib.request.Request(url, headers={"User-Agent": "Snoutbook-smoke/1.0"})
    with urllib.request.urlopen(request, timeout=30) as response:  # noqa: S310 — fixed test URL
        dest.write_bytes(response.read())
    return dest


def _load_pipeline(settings: Settings) -> tuple[RealPipeline, InMemoryAdminStore]:
    print(
        f"loading models: detector={settings.active_detector} "
        f"embedder={settings.active_embedder} breed={settings.active_breed} ..."
    )
    detector = build_detector(settings.active_detector)
    embedder = build_embedder(settings.active_embedder)
    breed = build_breed(settings.active_breed)
    print(f"models loaded (embedding dim = {embedder.dim})")
    store = InMemoryAdminStore()
    pipeline = RealPipeline(settings, detector, embedder, breed, VectorIndex(embedder.dim), store)
    return pipeline, store


def main() -> int:
    parser = argparse.ArgumentParser(description="Snoutbook real-model pipeline smoke")
    parser.add_argument("images", nargs="*", help="dog photo paths (default: download one)")
    parser.add_argument("--detector", default="ssdlite-mnv3-v1")
    parser.add_argument("--embedder", default="dinov2-s-v1")
    parser.add_argument("--breed", default="breed-imagenet-dogclasses-v1")
    args = parser.parse_args()

    setup_logging("dev")
    settings = Settings(
        stub_pipeline=False,
        active_detector=args.detector,
        active_embedder=args.embedder,
        active_breed=args.breed,
    )

    scratch = Path(__file__).resolve().parent.parent / ".smoke"
    scratch.mkdir(exist_ok=True)
    image_paths = [Path(p) for p in args.images]
    if not image_paths:
        print(f"no images given; downloading a test dog from {_DEFAULT_DOG_URL}")
        image_paths = [_download(_DEFAULT_DOG_URL, scratch / "dog.jpg")]

    pipeline, store = _load_pipeline(settings)

    # Index each photo as its own dog.
    for i, path in enumerate(image_paths):
        dog_id, photo_id = f"dog{i}", f"dog{i}-p0"
        # The dog must exist before a photo can be indexed for it: _index_image
        # refuses to write an embedding for a dog with no registrant, so that the
        # index path cannot conjure `dogs/{anything}` around firestore.rules.
        store.dog_registrant[dog_id] = "smoke-registrant-uid"
        # The Storage path is *derived*, never passed (BUG-009) — seed the store
        # at exactly the path the pipeline will look up.
        store.images[canonical_storage_path(dog_id, photo_id)] = path.read_bytes()
        result = pipeline.index_photo(dog_id, photo_id)
        quality = result.quality.model_dump(by_alias=True)
        print(
            f"  indexed {path.name} as {dog_id}: "
            f"quality={quality} breedWritten={result.breed_written}"
        )
    print(f"index size = {pipeline.index_size}")

    # Re-scan each; it must identify itself top-1.
    correct = 0
    for i, path in enumerate(image_paths):
        response = pipeline.analyze(path.read_bytes(), geohash=None)
        top = response.match.candidates[0] if response.match.candidates else None
        breed = response.breed
        breed_str = (
            f"{breed.top[0].label}({breed.top[0].confidence}) indie={breed.indie_or_mix}"
            if breed
            else "omitted"
        )
        hit = top.dog_id if top else "none"
        ok = hit == f"dog{i}"
        correct += ok
        print(
            f"  scan {path.name}: found={response.detection.found} "
            f"band={response.match.band} top={hit}({top.score if top else 0.0}) "
            f"breed={breed_str} {'OK' if ok else 'MISS'}"
        )

    total = len(image_paths)
    print(f"\nself-identification: {correct}/{total} top-1 correct")
    # A single dog trivially self-matches; the value is that the whole stack ran.
    if correct < total:
        print("FAIL: at least one dog did not identify itself top-1", file=sys.stderr)
        return 1
    print("PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

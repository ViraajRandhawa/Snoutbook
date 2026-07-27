"""Embedder bake-off — measures what an embedder actually does to real dogs.

The evaluation behind Q-003/Q-004 and the calibration procedure in
docs/03-ai/confidence-and-matching.md, runnable on any photo set laid out as one
directory per dog::

    gallery/
      <dogId-or-name>/  photo1.jpg  photo2.jpg  ...
      <another-dog>/    photo1.jpg

It runs the **real** pipeline stages (detector -> quality gate -> embedder), so
what it measures is what the service would do, not a reimplementation of it. Every
photo is first pushed through the app's client-side normalization (longest edge
1280, JPEG q80) because scans arrive that way and embeddings are not comparable
across different resize/encode paths — the lesson of BUG-007.

Reports, per embedder:

* **same-dog vs different-dog** cosine distributions — the separation that decides
  whether identification is possible at all;
* **leave-one-photo-out top-1 accuracy** — each photo scanned against a gallery
  holding every other photo, which is exactly what ``/v1/analyze`` does;
* **band outcomes** under the current config, plus the separation statistic from
  ADR-0019, so thresholds can be set from the numbers instead of guessed.

Usage::

    python scripts/embedder_bakeoff.py --gallery ./field-v1 \
        --embedders dinov2-s-v1,dinov2-s-v2

Requires the ML extras (torch/timm) — it is an offline analysis tool, never
imported by the service.
"""

from __future__ import annotations

import argparse
import io
import statistics
import sys
import time
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.config import Settings  # noqa: E402
from app.errors import LowQuality, NoDogDetected  # noqa: E402
from app.pipeline.base import decode_image  # noqa: E402
from app.pipeline.gate import gate  # noqa: E402
from app.pipeline.ranking import separation  # noqa: E402
from app.pipeline.registry import build_detector, build_embedder  # noqa: E402

CLIENT_MAX_EDGE = 1280  # ADR-0014 — must track app/lib/core/images/image_pipeline.dart
CLIENT_JPEG_QUALITY = 80


@dataclass
class Photo:
    dog_id: str
    path: Path
    vector: list[float]


def normalize_like_client(raw: bytes) -> bytes:
    """Re-encode as the Flutter app does before upload (ADR-0014)."""
    from PIL import Image

    opened = Image.open(io.BytesIO(raw))
    opened.load()
    image = opened.convert("RGB")
    longest = max(image.width, image.height)
    if longest > CLIENT_MAX_EDGE:
        scale = CLIENT_MAX_EDGE / longest
        image = image.resize(
            (round(image.width * scale), round(image.height * scale)), Image.Resampling.BILINEAR
        )
    buffer = io.BytesIO()
    image.save(buffer, format="JPEG", quality=CLIENT_JPEG_QUALITY)
    return buffer.getvalue()


def load_gallery(root: Path) -> list[tuple[str, Path]]:
    entries = [
        (directory.name, path)
        for directory in sorted(root.iterdir())
        if directory.is_dir()
        for path in sorted(directory.iterdir())
        if path.suffix.lower() in {".jpg", ".jpeg", ".png"}
    ]
    if not entries:
        raise SystemExit(f"No photos under {root} (expected {root}/<dogId>/<photo>.jpg)")
    return entries


def embed_all(
    entries: list[tuple[str, Path]], embedder_id: str, settings: Settings
) -> tuple[list[Photo], dict[str, int], float]:
    """Run detector -> gate -> embedder over every photo. Returns the embedded
    photos, a count of gate rejections by reason, and mean embed seconds."""
    detector = build_detector(settings.active_detector)
    embedder = build_embedder(embedder_id)

    photos: list[Photo] = []
    rejected: dict[str, int] = {}
    elapsed = 0.0
    for dog_id, path in entries:
        image = decode_image(normalize_like_client(path.read_bytes()))
        try:
            crop, _quality, _primary = gate(image, detector.detect(image), settings)
        except NoDogDetected:
            rejected["no_dog"] = rejected.get("no_dog", 0) + 1
            continue
        except LowQuality as exc:
            rejected[exc.reason] = rejected.get(exc.reason, 0) + 1
            continue
        started = time.perf_counter()
        vector = embedder.embed(crop)
        elapsed += time.perf_counter() - started
        photos.append(Photo(dog_id=dog_id, path=path, vector=vector.tolist()))
    return photos, rejected, elapsed / max(1, len(photos))


def pair_scores(photos: list[Photo]) -> tuple[list[float], list[float]]:
    """(same-dog, different-dog) cosine similarities over every photo pair."""
    same: list[float] = []
    different: list[float] = []
    for i, a in enumerate(photos):
        for b in photos[i + 1 :]:
            score = sum(x * y for x, y in zip(a.vector, b.vector, strict=True))
            (same if a.dog_id == b.dog_id else different).append(score)
    return same, different


def leave_one_out(photos: list[Photo], settings: Settings) -> dict[str, object]:
    """Scan each photo against a gallery of all the others — the real /v1/analyze
    shape, including per-dog max aggregation and the band policy."""
    from app.api.schemas import Candidate
    from app.pipeline.ranking import band_for

    multi_photo = {
        dog for dog in {p.dog_id for p in photos} if sum(1 for p in photos if p.dog_id == dog) > 1
    }
    queries = [p for p in photos if p.dog_id in multi_photo]

    correct = 0
    bands: dict[str, int] = {}
    top_scores: list[float] = []
    separations: list[float] = []
    for query in queries:
        best: dict[str, float] = {}
        for other in photos:
            if other is query:
                continue
            score = sum(x * y for x, y in zip(query.vector, other.vector, strict=True))
            best[other.dog_id] = max(best.get(other.dog_id, -2.0), score)
        ranked = sorted(best.items(), key=lambda kv: kv[1], reverse=True)
        candidates = [Candidate(dogId=d, score=round(s, 4)) for d, s in ranked]

        if candidates and candidates[0].dog_id == query.dog_id:
            correct += 1
        band = band_for(candidates, settings)
        bands[band] = bands.get(band, 0) + 1
        if candidates:
            top_scores.append(candidates[0].score)
        sep = separation(candidates, settings)
        if sep is not None:
            separations.append(sep)

    return {
        "queries": len(queries),
        "top1": correct / len(queries) if queries else 0.0,
        "bands": bands,
        "top_scores": top_scores,
        "separations": separations,
    }


def describe(values: list[float]) -> str:
    if not values:
        return "n=0"
    ordered = sorted(values)
    return (
        f"n={len(values)} min={ordered[0]:.3f} p05={_pct(ordered, 0.05):.3f} "
        f"median={statistics.median(ordered):.3f} p95={_pct(ordered, 0.95):.3f} "
        f"max={ordered[-1]:.3f} mean={statistics.fmean(ordered):.3f}"
    )


def _pct(ordered: list[float], q: float) -> float:
    if not ordered:
        return float("nan")
    return ordered[min(len(ordered) - 1, max(0, int(round(q * (len(ordered) - 1)))))]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gallery", type=Path, required=True, help="root of <dogId>/ dirs")
    parser.add_argument("--embedders", default="dinov2-s-v2", help="comma-separated model ids")
    args = parser.parse_args()

    settings = Settings()
    entries = load_gallery(args.gallery)
    dogs = len({dog for dog, _ in entries})
    print(f"gallery: {len(entries)} photos across {dogs} dogs\n")

    for embedder_id in args.embedders.split(","):
        embedder_id = embedder_id.strip()
        print(f"=== {embedder_id} ===")
        photos, rejected, mean_embed = embed_all(entries, embedder_id, settings)
        print(f"embedded {len(photos)}/{len(entries)}  gate rejections: {rejected or 'none'}")
        print(f"mean embed time: {mean_embed * 1000:.0f} ms/crop  dim={len(photos[0].vector)}")

        same, different = pair_scores(photos)
        print(f"  same-dog     {describe(same)}")
        print(f"  different-dog{describe(different)}")
        if same and different:
            overlap = sum(1 for d in different if d >= min(same)) / len(different)
            print(
                f"  separation: worst same-dog {min(same):.3f} vs best different-dog "
                f"{max(different):.3f}  ({overlap:.1%} of impostors score above the "
                f"weakest true pair)"
            )

        loo = leave_one_out(photos, settings)
        print(
            f"  leave-one-out: {loo['queries']} queries  top-1 {loo['top1']:.1%}  "
            f"bands {loo['bands']}"
        )
        print(f"  top scores   {describe(loo['top_scores'])}")  # type: ignore[arg-type]
        print(f"  separations  {describe(loo['separations'])}\n")  # type: ignore[arg-type]


if __name__ == "__main__":
    main()

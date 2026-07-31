"""Cross-photo recognition evaluation against the REAL pipeline.

The test that matters: enrol a dog from some photos, then scan with photos the
system has **never seen**, and ask whether it names the right dog. Self-matching
a photo against itself (what `smoke_pipeline.py` does) proves the stack runs, not
that it recognises anything.

Runs the actual `RealPipeline` with production model ids against an in-memory
store — same detector, same quality gate, same embedder, same FAISS index, same
ranking and banding as Cloud Run. Only Firebase is swapped out.

Protocol per dog:
    enrol = first N photos that pass the gate  (stands in for the wizard)
    probe = every remaining photo              (stands in for a stranger's scan)
Distractor photos are enrolled one-dog-per-photo: they are the gallery a real
scan competes against, and `indie/` is the actual target population.

    python scripts/fetch_eval_dogs.py dogset          # build the set
    PYTHONPATH=. KMP_DUPLICATE_LIB_OK=TRUE \
        python scripts/crossphoto_eval.py --root dogset

`KMP_DUPLICATE_LIB_OK=TRUE` is needed on macOS: torch and faiss each link their
own OpenMP runtime and the second one to load aborts the process.

This is the shape `field-v1`'s bake-off (F010-T2, closes Q-003) takes at scale on
real Indian street dogs. It is **not** a substitute for that: web photos of
mostly Western pedigree dogs answer a different question. It measured
[BUG-029](../../docs/07-tracking/bugs.md) — the detector's blindness to
black-coated dogs — which nine hand-picked photos had not surfaced.
"""

from __future__ import annotations

import argparse
import sys
from collections import defaultdict
from pathlib import Path

from app.admin.store import InMemoryAdminStore
from app.config import Settings
from app.errors import LowQuality, NoDogDetected
from app.logging_config import setup_logging
from app.pipeline.real import RealPipeline
from app.pipeline.registry import build_breed, build_detector, build_embedder
from app.search.index import VectorIndex

INDIVIDUALS = ["champ", "major", "commander", "bo", "sunny", "barney", "buddy"]
DISTRACTOR_DIR = "indie"


def build(settings: Settings) -> tuple[RealPipeline, InMemoryAdminStore]:
    print(
        f"loading models: detector={settings.active_detector} "
        f"embedder={settings.active_embedder} breed={settings.active_breed}"
    )
    det = build_detector(settings.active_detector)
    emb = build_embedder(settings.active_embedder)
    brd = build_breed(settings.active_breed)
    store = InMemoryAdminStore()
    pipe = RealPipeline(settings, det, emb, brd, VectorIndex(emb.dim), store)
    print(f"models loaded (dim={emb.dim})\n")
    return pipe, store


def enrol(
    pipe: RealPipeline, store: InMemoryAdminStore, dog_id: str, path: Path, i: int
) -> tuple[bool, str]:
    # A dog must exist (have a registrant) before a photo can be indexed for it —
    # the defence-in-depth check in _index_image. Stands in for the wizard having
    # created the dog doc.
    store.dog_registrant.setdefault(dog_id, "test-registrant-uid")
    photo_id = f"{dog_id}-p{i}"
    store.images[f"dogs/{dog_id}/photos/{photo_id}.jpg"] = path.read_bytes()
    try:
        pipe.index_photo(dog_id, photo_id)
        return True, "ok"
    except NoDogDetected:
        return False, "no-dog"
    except LowQuality as e:
        return False, f"low-quality({getattr(e, 'reason', '?')})"
    except Exception as e:  # noqa: BLE001
        return False, f"error({type(e).__name__})"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default="dogset")
    ap.add_argument("--enrol", type=int, default=3, help="photos enrolled per dog")
    ap.add_argument("--detector", default="ssdlite-mnv3-v1")
    ap.add_argument("--embedder", default="dinov2-s-v2")
    ap.add_argument("--breed", default="breed-imagenet-dogclasses-v1")
    args = ap.parse_args()

    setup_logging("prod")  # quiet; we print our own report
    import logging

    logging.getLogger("pawid").setLevel(logging.ERROR)

    settings = Settings(
        stub_pipeline=False,
        active_detector=args.detector,
        active_embedder=args.embedder,
        active_breed=args.breed,
        pipeline_version="2026-07-c",
    )
    pipe, store = build(settings)
    root = Path(args.root)

    # ---------- enrolment ----------
    print("=" * 74)
    print("ENROLMENT  (registration)")
    print("=" * 74)
    probes: dict[str, list[Path]] = {}
    gate_rejects: list[str] = []

    for dog in INDIVIDUALS:
        photos = sorted((root / dog).glob("*.jpg"))
        enrolled, used = 0, []
        for idx, p in enumerate(photos):
            if enrolled >= args.enrol:
                break
            ok, why = enrol(pipe, store, dog, p, idx)
            if ok:
                enrolled += 1
                used.append(p)
            else:
                gate_rejects.append(f"{dog}/{p.name}: {why}")
        probes[dog] = [p for p in photos if p not in used]
        print(f"  {dog:11s} enrolled {enrolled}  probes {len(probes[dog]):3d}")

    # Indie distractors: one dog per photo.
    n_dis = 0
    for i, p in enumerate(sorted((root / DISTRACTOR_DIR).glob("*.jpg"))):
        ok, why = enrol(pipe, store, f"indie{i:02d}", p, 0)
        if ok:
            n_dis += 1
        else:
            gate_rejects.append(f"indie/{p.name}: {why}")
    print(f"  {'indie':11s} enrolled {n_dis} distractor dogs")
    print(
        f"\nindex size = {pipe.index_size} vectors "
        f"({len(INDIVIDUALS)} known dogs + {n_dis} distractors)"
    )
    print(f"gate rejected {len(gate_rejects)} photos during enrolment")

    # ---------- scanning ----------
    print("\n" + "=" * 74)
    print("SCANNING  (held-out photos the system has never seen)")
    print("=" * 74)
    tot = hit = 0
    bands: dict[str, int] = defaultdict(int)
    per_dog: dict[str, list[tuple[bool, float, str]]] = defaultdict(list)
    confusions: list[str] = []
    scan_rejects = 0

    for dog in INDIVIDUALS:
        print(f"\n  --- {dog} ---")
        for p in probes[dog]:
            try:
                r = pipe.analyze(p.read_bytes(), geohash=None)
            except (NoDogDetected, LowQuality) as e:
                scan_rejects += 1
                print(f"    {p.name[:44]:46s} REJECTED {type(e).__name__}")
                continue
            except Exception as e:  # noqa: BLE001
                scan_rejects += 1
                print(f"    {p.name[:44]:46s} ERROR {type(e).__name__}")
                continue
            cands = r.match.candidates
            if not cands:
                scan_rejects += 1
                print(f"    {p.name[:44]:46s} no candidates")
                continue
            top = cands[0]
            ok = top.dog_id == dog
            tot += 1
            hit += ok
            bands[r.match.band] += 1
            per_dog[dog].append((ok, top.score, r.match.band))
            if not ok:
                confusions.append(f"{dog} -> {top.dog_id} ({top.score:.3f})")
            mark = "OK  " if ok else "MISS"
            print(
                f"    {p.name[:44]:46s} {mark} top={top.dog_id:11s} "
                f"score={top.score:.3f} band={r.match.band}"
            )

    # ---------- report ----------
    print("\n" + "=" * 74)
    print("RESULT")
    print("=" * 74)
    print(f"\n  gallery: {pipe.index_size} vectors, {len(INDIVIDUALS) + n_dis} dogs")
    print(f"  scans:   {tot} held-out photos ({scan_rejects} rejected before ranking)\n")
    print(f"  {'dog':12s} {'top-1':>10s}  {'mean score':>10s}  bands")
    print(f"  {'-' * 12} {'-' * 10}  {'-' * 10}  {'-' * 22}")
    for dog in INDIVIDUALS:
        rows = per_dog[dog]
        if not rows:
            print(f"  {dog:12s} {'no probes':>10s}")
            continue
        c = sum(1 for ok, _, _ in rows if ok)
        mean = sum(s for _, s, _ in rows) / len(rows)
        bb = defaultdict(int)
        for _, _, b in rows:
            bb[b] += 1
        bstr = " ".join(f"{k}:{v}" for k, v in sorted(bb.items()))
        print(f"  {dog:12s} {c:4d}/{len(rows):<5d} {mean:10.3f}  {bstr}")

    acc = hit / tot if tot else 0.0
    print(f"\n  OVERALL top-1: {hit}/{tot} = {acc:.1%}")
    print(f"  band distribution: {dict(bands)}")
    if confusions:
        print(f"\n  confusions ({len(confusions)}):")
        for c in confusions:
            print(f"    {c}")
    if gate_rejects:
        print(f"\n  enrolment gate rejects ({len(gate_rejects)}):")
        for g in gate_rejects[:25]:
            print(f"    {g}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

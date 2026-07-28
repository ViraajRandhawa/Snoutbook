"""Backfill embeddings for the active model (F010-T6).

Re-embeds every body/face photo in Firestore under the configured ACTIVE_EMBEDDER
and writes the vector + quality back. Used now to index M1's already-registered
dogs, and forever after for model swaps (docs/03-ai/embedding-and-search.md#model-
swap-procedure). Idempotent: re-running overwrites the same photo fields.

Requires Firebase credentials (GOOGLE_APPLICATION_CREDENTIALS) — an ops script run
against a real project, not part of the offline test surface.

    python scripts/backfill_embeddings.py --dry-run
    python scripts/backfill_embeddings.py --limit 50
"""

from __future__ import annotations

import argparse
import logging
import sys
from pathlib import Path

# Run as `python scripts/backfill_embeddings.py` (as this module's usage line and
# the deployment docs both say) and only `scripts/` lands on the path, not the
# service root — so every `app.*` import below fails before argparse is reached.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.admin.firebase import FirebaseAdminStore  # noqa: E402
from app.config import Settings  # noqa: E402
from app.errors import InvalidImage, LowQuality, NoDogDetected, NotFound  # noqa: E402
from app.logging_config import setup_logging  # noqa: E402
from app.pipeline.real import RealPipeline  # noqa: E402
from app.pipeline.registry import build_breed, build_detector, build_embedder  # noqa: E402
from app.search.index import VectorIndex  # noqa: E402

logger = logging.getLogger("pawid")


def main() -> int:
    parser = argparse.ArgumentParser(description="Backfill PawID embeddings")
    parser.add_argument("--limit", type=int, default=0, help="max photos (0 = all)")
    parser.add_argument("--dry-run", action="store_true", help="list photos, write nothing")
    args = parser.parse_args()

    settings = Settings(stub_pipeline=False)
    setup_logging(settings.env)
    if settings.active_embedder == "none":
        parser.error("ACTIVE_EMBEDDER is 'none' — set it to the model to backfill.")

    store = FirebaseAdminStore(settings)
    photos = list(store.iter_indexable_photos())
    if args.limit:
        photos = photos[: args.limit]
    logger.info("backfill: %d photos for %s", len(photos), settings.active_embedder)

    if args.dry_run:
        for dog_id, photo_id, payload in photos:
            state = "unreadable" if payload is None else f"{len(payload)} bytes"
            logger.info("would index dogs/%s/photos/%s (%s)", dog_id, photo_id, state)
        return 0

    # A throwaway index — the write to Firestore is the point; the live service
    # rebuilds its own index on boot.
    detector = build_detector(settings.active_detector)
    embedder = build_embedder(settings.active_embedder)
    breed = build_breed(settings.active_breed)
    pipeline = RealPipeline(settings, detector, embedder, breed, VectorIndex(embedder.dim), store)

    indexed = 0
    skipped: list[tuple[str, str, str]] = []  # (dogId, photoId, reason)
    for dog_id, photo_id, payload in photos:
        if payload is None:
            skipped.append((dog_id, photo_id, "unreadable (no Storage object, no inline data)"))
            logger.warning("skip dogs/%s/photos/%s: unreadable", dog_id, photo_id)
            continue
        try:
            pipeline.index_photo_bytes(dog_id, photo_id, payload)
            indexed += 1
        except (NoDogDetected, LowQuality, NotFound, InvalidImage) as exc:
            skipped.append((dog_id, photo_id, f"{type(exc).__name__}: {exc}"))
            logger.warning("skip dogs/%s/photos/%s: %s", dog_id, photo_id, exc)

    logger.info("backfill done: %d indexed, %d skipped", indexed, len(skipped))
    if skipped:
        # Non-zero exit on ANY skip (BUG-011). This script is documented in three
        # places as *the* safety net for photos that fail to index — and it spent
        # its whole life reporting success while silently dropping an entire
        # dog's worth of them. A safety net that can quietly do nothing is worse
        # than no safety net, because it is trusted.
        for dog_id, photo_id, reason in skipped:
            logger.error("NOT INDEXED dogs/%s/photos/%s — %s", dog_id, photo_id, reason)
        logger.error(
            "%d photo(s) were not indexed; those dogs may be unfindable by any scan",
            len(skipped),
        )
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

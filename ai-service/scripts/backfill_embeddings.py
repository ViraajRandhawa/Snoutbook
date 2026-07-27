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
from app.errors import LowQuality, NoDogDetected  # noqa: E402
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
        for dog_id, photo_id, path in photos:
            logger.info("would index dogs/%s/photos/%s (%s)", dog_id, photo_id, path)
        return 0

    # A throwaway index — the write to Firestore is the point; the live service
    # rebuilds its own index on boot.
    detector = build_detector(settings.active_detector)
    embedder = build_embedder(settings.active_embedder)
    breed = build_breed(settings.active_breed)
    pipeline = RealPipeline(settings, detector, embedder, breed, VectorIndex(embedder.dim), store)

    indexed = skipped = 0
    for dog_id, photo_id, storage_path in photos:
        try:
            pipeline.index_photo(dog_id, photo_id, storage_path)
            indexed += 1
        except (NoDogDetected, LowQuality) as exc:
            skipped += 1
            logger.warning("skip dogs/%s/photos/%s: %s", dog_id, photo_id, exc)
    logger.info("backfill done: %d indexed, %d skipped (gate)", indexed, skipped)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

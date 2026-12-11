"""FAISS vector index (F-010): exact cosine search over the full corpus.

``IndexFlatIP`` (inner product = cosine on L2-normalized vectors) wrapped in
``IndexIDMap``. At pilot scale (<= thousands of vectors) brute force beats any ANN
on both latency and recall (ADR-0007). FAISS row ids are int64; we keep the
photoId <-> int and int -> (photoId, dogId) maps in memory, rebuilt with the index.

faiss is imported inside the constructor, never at module import — the app and
tests stay importable without it (Coding Standards § Python structure).
"""

from __future__ import annotations

from collections.abc import Iterable, Sequence
from dataclasses import dataclass


@dataclass(frozen=True)
class Neighbor:
    """One search hit: which photo (of which dog) and its raw cosine score."""

    photo_id: str
    dog_id: str
    score: float


class VectorIndex:
    """In-memory FAISS index with photoId bookkeeping and idempotent add."""

    def __init__(self, dim: int) -> None:
        import faiss  # heavy — deferred to startup

        self._faiss = faiss
        self.dim = dim
        self._index = faiss.IndexIDMap(faiss.IndexFlatIP(dim))
        self._photo_to_int: dict[str, int] = {}
        self._int_to_meta: dict[int, tuple[str, str]] = {}
        self._next_int = 0

    @property
    def size(self) -> int:
        return int(self._index.ntotal)

    def add(self, photo_id: str, dog_id: str, vector: Sequence[float]) -> None:
        """Add or replace a photo's vector. Re-adding the same photoId overwrites
        (idempotent index path — same photoId, replaced vector)."""
        import numpy as np

        if photo_id in self._photo_to_int:
            self.remove(photo_id)
        int_id = self._next_int
        self._next_int += 1
        self._photo_to_int[photo_id] = int_id
        self._int_to_meta[int_id] = (photo_id, dog_id)
        vec = np.asarray(vector, dtype="float32").reshape(1, -1)
        self._index.add_with_ids(vec, np.asarray([int_id], dtype="int64"))

    def dog_of(self, photo_id: str) -> str | None:
        """The dog a photo's vector is filed under, or None if it isn't here."""
        int_id = self._photo_to_int.get(photo_id)
        return None if int_id is None else self._int_to_meta[int_id][1]

    def remove(self, photo_id: str) -> bool:
        """Remove a photo's vector. Missing photoId -> False (converges on rebuild)."""
        import numpy as np

        int_id = self._photo_to_int.pop(photo_id, None)
        if int_id is None:
            return False
        self._int_to_meta.pop(int_id, None)
        self._index.remove_ids(np.asarray([int_id], dtype="int64"))
        return True

    def remove_dog(self, dog_id: str) -> int:
        """Remove every photo of a dog (archive/delete, ADR-0029). Returns how many."""
        photo_ids = [pid for pid, did in self._int_to_meta.values() if did == dog_id]
        for photo_id in photo_ids:
            self.remove(photo_id)
        return len(photo_ids)

    def rebuild(self, records: Iterable[tuple[str, str, Sequence[float]]]) -> None:
        """Rebuild the whole index from (photoId, dogId, vector) records.

        The boot-recovery path: a fresh IndexFlatIP + IDMap and empty maps, then a
        batched add. Batching keeps the rebuild inside the <=15 s ADR-0007 budget.
        """
        import numpy as np

        self._index = self._faiss.IndexIDMap(self._faiss.IndexFlatIP(self.dim))
        self._photo_to_int.clear()
        self._int_to_meta.clear()
        self._next_int = 0

        vectors: list[list[float]] = []
        int_ids: list[int] = []
        for photo_id, dog_id, vector in records:
            int_id = self._next_int
            self._next_int += 1
            self._photo_to_int[photo_id] = int_id
            self._int_to_meta[int_id] = (photo_id, dog_id)
            vectors.append(list(vector))
            int_ids.append(int_id)
        if vectors:
            self._index.add_with_ids(
                np.asarray(vectors, dtype="float32"),
                np.asarray(int_ids, dtype="int64"),
            )

    def search(
        self,
        vector: Sequence[float],
        k: int,
        *,
        also_from: frozenset[str] | None = None,
        also_k: int = 0,
    ) -> list[Neighbor]:
        """Top-k neighbors by cosine. Empty index -> [] (the no-match path).

        With ``also_from`` (a set of dogIds), the best ``also_k`` photos of those
        dogs are added even when they rank below the global top-k (ADR-0029: a
        nearby dog of the right breed is always considered). That pass scores
        the whole index, which at pilot scale is the same brute force ADR-0007
        already chose; results stay sorted by score, without duplicates.
        """
        import numpy as np

        if self.size == 0:
            return []
        wide = bool(also_from) and also_k > 0
        vec = np.asarray(vector, dtype="float32").reshape(1, -1)
        scores, ids = self._index.search(vec, self.size if wide else min(k, self.size))
        neighbors: list[Neighbor] = []
        extra = 0
        for rank, (score, int_id) in enumerate(
            zip(scores[0].tolist(), ids[0].tolist(), strict=True)
        ):
            if int_id == -1:
                continue
            meta = self._int_to_meta.get(int(int_id))
            if meta is None:
                continue
            if rank >= k:
                if not wide or extra >= also_k:
                    break
                if also_from is None or meta[1] not in also_from:
                    continue
                extra += 1
            neighbors.append(Neighbor(photo_id=meta[0], dog_id=meta[1], score=float(score)))
        return neighbors

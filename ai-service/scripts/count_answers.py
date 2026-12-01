"""Read-only counts behind ADR-0040: what plain "yes" answers (no pick) have taught,
and dogs without ``kind``. Prints counts only; reads no crop, name or uid.

    GOOGLE_APPLICATION_CREDENTIALS=key.json python scripts/count_answers.py <project-id>
"""

from __future__ import annotations

import sys
from collections import Counter

import firebase_admin
from firebase_admin import firestore

FIELDS = ["answer", "status", "trainingOk", "pick.modelId", "learned.addedAt", "learned.skipped"]


def main(project: str) -> None:
    firebase_admin.initialize_app(options={"projectId": project})
    db = firestore.client()
    counts: Counter[str] = Counter()
    query = db.collection("scanConfirmations").where("answer", "==", "yes").select(FIELDS)
    for snap in query.stream():
        data = snap.to_dict() or {}
        kind = "pick" if "pick" in data else "plain"
        opt = "opt-in" if data.get("trainingOk") is True else "no opt-in"
        learned = data.get("learned") or {}
        state = "learned" if "addedAt" in learned and "skipped" not in learned else "not learned"
        counts[f"{kind}, {opt}, {data.get('status')}, {state}"] += 1
    for name, n in sorted(counts.items()):
        print(f"{n:6}  {name}")
    dogs = [s.to_dict() or {} for s in db.collection("dogs").select(["kind"]).stream()]
    print(f"{len(dogs):6}  dogs\n{sum('kind' not in d for d in dogs):6}  dogs without kind")


if __name__ == "__main__":
    main(sys.argv[1])

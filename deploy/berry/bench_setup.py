"""Bench inputs for ADR-0032, run inside the snoutbook-ai image (it has firebase_admin).

1. Mints an ID token for the bench uid: a custom token signed locally with the
   service-account key (no IAM call), exchanged at identitytoolkit with the
   app's dev web API key. This creates that one Auth user in the dev project;
   General deletes it after the bench. Firestore is not written.
2. Copies a few indexed dev photos (inlineData, one per dog) so the bench also
   measures the match path. That is a single limited read.

    docker run --rm --user 1000:1000 --env-file /srv/docker/snoutbook/models.env \
      -e GOOGLE_APPLICATION_CREDENTIALS=/run/secrets/firebase-sa.json \
      -e WEB_API_KEY=<dev web key> \
      -v /srv/appdata/snoutbook-ai/firebase-sa.json:/run/secrets/firebase-sa.json:ro \
      -v /srv/backups/tmp-test/snoutbook-ai:/out -v $PWD/deploy/berry:/b:ro \
      snoutbook-ai:current python /b/bench_setup.py
"""

from __future__ import annotations

import base64
import json
import os
import urllib.request
from pathlib import Path

import firebase_admin
from firebase_admin import auth, firestore

OUT = Path("/out")
UID = os.environ.get("BENCH_UID", "sb7-bench")
PROJECT = "pawid-app-dev2"

firebase_admin.initialize_app(options={"projectId": PROJECT})

custom = auth.create_custom_token(UID).decode()
req = urllib.request.Request(
    "https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key="
    + os.environ["WEB_API_KEY"],
    data=json.dumps({"token": custom, "returnSecureToken": True}).encode(),
    headers={"Content-Type": "application/json"},
)
with urllib.request.urlopen(req, timeout=20) as r:
    id_token = json.loads(r.read())["idToken"]
tok = OUT / "token"
tok.write_text(id_token)
tok.chmod(0o600)
print("token written (not shown)")

if os.environ.get("SKIP_PHOTOS") != "1":
    db = firestore.client()
    q = (
        db.collection_group("photos")
        .where("embeddingModelId", "==", os.environ["ACTIVE_EMBEDDER"])
        .select(["inlineData"])
        .limit(int(os.environ.get("PHOTO_LIMIT", "16")))
    )
    d = OUT / "indexed"
    d.mkdir(exist_ok=True)
    seen: set[str] = set()
    for doc in q.stream():
        dog = doc.reference.parent.parent.id if doc.reference.parent.parent else doc.id
        inline = (doc.to_dict() or {}).get("inlineData")
        if dog in seen or not isinstance(inline, str) or not inline:
            continue
        seen.add(dog)
        (d / f"{len(seen)}.jpg").write_bytes(base64.b64decode(inline))
        if len(seen) >= 6:
            break
    print(f"indexed photos: {len(seen)} dogs")

"""One-off name resync for round 8 (R12): make every board name the person's own.

The app shows the Firebase Auth display name (what they typed, or Apple's or
Google's), the board shows ``users/{uid}.displayName`` copied onto
``scores/{uid}.name``. ``users`` was only written when the doc was created, so a
name that changed in Auth any other way than the Settings rename left the board
behind ("nanaki randhawa" on the board, "derek randhawa" in the app). This pass:

- takes the Auth name when it is a real one, else the users doc's real name;
- writes it to ``users/{uid}.displayName`` (update, ``createdAt`` untouched) and
  ``scores/{uid}.name`` when they differ;
- takes generated names ("Warm Buddy") and "Someone" off scores (no row until
  the app's name sheet asks them).

Dry run by default: it writes a diff file and changes nothing. ``--write``
applies exactly that diff (General runs it, Vortex's rule)::

    python resync_names.py --creds /run/secrets/firebase-sa.json --out diff.tsv
    python resync_names.py --creds ... --out applied.tsv --write
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Iterable, Mapping
from dataclasses import dataclass
from typing import Any

from scoreboard import real_name


@dataclass(frozen=True)
class NameFix:
    uid: str
    auth: str | None
    user: str | None
    score: str | None
    has_score: bool
    name: str | None  # the name both docs get; None: no real name anywhere

    @property
    def user_changes(self) -> bool:
        return self.name is not None and self.user != self.name

    @property
    def score_changes(self) -> bool:
        return self.has_score and self.score != self.name

    def row(self) -> str:
        def show(s: str | None) -> str:
            return "-" if s is None else s

        what = ",".join(
            w for w, on in (("users", self.user_changes), ("scores", self.score_changes)) if on
        )
        return "\t".join(
            (self.uid[:6], show(self.auth), show(self.user), show(self.score), show(self.name), what)
        )


HEADER = "uid\tauth name\tusers.displayName\tscores.name\tnew name\twrites"


def plan(
    auth_names: Mapping[str, str | None],
    users: Mapping[str, Mapping[str, Any]],
    scores: Mapping[str, Mapping[str, Any]],
) -> list[NameFix]:
    """The changes, one per uid that needs any, sorted by uid. Pure."""
    fixes = []
    for uid in sorted(set(users) | set(scores)):
        auth = real_name(auth_names.get(uid))
        raw_user = users.get(uid, {}).get("displayName")
        user = raw_user if isinstance(raw_user, str) else None
        raw_score = scores.get(uid, {}).get("name")
        score = raw_score if isinstance(raw_score, str) else None
        name = auth or real_name(user)
        fix = NameFix(uid, auth, user, score, uid in scores, name)
        if fix.user_changes or fix.score_changes:
            fixes.append(fix)
    return fixes


def apply(db: Any, fixes: Iterable[NameFix]) -> int:
    from google.cloud.firestore_v1 import DELETE_FIELD  # only on a real write

    n = 0
    for f in fixes:
        if f.user_changes:
            db.collection("users").document(f.uid).update({"displayName": f.name})
            n += 1
        if f.score_changes:
            value = DELETE_FIELD if f.name is None else f.name
            db.collection("scores").document(f.uid).update({"name": value})
            n += 1
    return n


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--creds", required=True, help="service account json path")
    ap.add_argument("--out", required=True, help="diff file (tab separated)")
    ap.add_argument("--write", action="store_true", help="apply; default is a dry run")
    a = ap.parse_args(argv)

    import firebase_admin
    from firebase_admin import auth, credentials, firestore

    firebase_admin.initialize_app(credentials.Certificate(a.creds))
    db = firestore.client()
    auth_names = {u.uid: u.display_name for u in auth.list_users().iterate_all()}
    users = {d.id: d.to_dict() or {} for d in db.collection("users").stream()}
    scores = {d.id: d.to_dict() or {} for d in db.collection("scores").stream()}
    fixes = plan(auth_names, users, scores)
    with open(a.out, "w", encoding="utf-8") as out:
        out.write(HEADER + "\n")
        out.writelines(f.row() + "\n" for f in fixes)
    unnamed = sum(1 for f in fixes if f.name is None)
    mode = "live" if a.write else "DRY RUN, nothing written"
    print(f"{mode}: {len(users)} users, {len(scores)} scores, {len(fixes)} to fix "
          f"({unnamed} with no real name anywhere); diff in {a.out}")
    if a.write:
        print(f"{apply(db, fixes)} documents updated")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

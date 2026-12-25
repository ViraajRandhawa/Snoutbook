"""Firestore -> Supabase, the one-time move (ADR-0049, plan § 5).

Two steps, so the live project is only ever read and the write side can be
rehearsed as often as needed:

``export``  reads every collection (and, when the service account may, the Auth
            user list) **read-only** into one JSON file, mode 600. Timestamps
            become ``{"$t": iso}`` and bytes ``{"$b": base64}``.
``load``    writes that file into Postgres in one transaction and the photos into
            Storage, then checks every foreign key and counts + a hash per table
            against what it meant to write. ``verify`` re-runs only the check.

Every Firebase uid becomes ``legacy_user_id(uid)``: a uuid5, so a second run
lands on the same rows (all writes are upserts). Each uid gets an ``auth.users``
row: a sign-in-less placeholder for a guest, or for anybody when there is no
Auth export; with the export, email/Google/Apple users get their identities, so
their first Supabase sign-in lands on the migrated account. Guests come over
through the claim (``public.claim_legacy_account``), which re-keys a
placeholder's rows to the person's new anonymous user.

The load runs with ``session_replication_role = replica``: the triggers that
stamp ``created_at``, guard clients and feed ``change_log`` stay off, so the old
times survive (restart the ai-service afterwards: it rebuilds its index from a
full read). Foreign keys are off too, which is why the load drops orphans first
and then checks every key before it commits.

Ephemeral collections are not moved: ``pendingMeets`` (10 minutes),
``confirmQuota`` (one day), ``pushLimits`` (two days) and ``pushTokens`` (FCM
tokens, useless to APNs: phones register again). Draft photos (ADR-0045) are
not moved either.
"""

from __future__ import annotations

import argparse
import base64
import datetime as dt
import hashlib
import json
import logging
import os
import struct
import sys
import uuid
from collections.abc import Iterable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Protocol

logger = logging.getLogger(__name__)

UTC = dt.UTC
LEGACY_NS = uuid.UUID("5b0f6a8e-3c1d-4e57-9a7c-6d2f1b0e9c41")
ZERO_INSTANCE = "00000000-0000-0000-0000-000000000000"

TOP = (
    "users",
    "dogs",
    "mapPins",
    "scans",
    "reports",
    "reportAlerts",
    "scores",
    "dogScores",
    "dogScanDays",
    "meets",
    "adds",
    "scanReceipts",
    "scanConfirmations",
    "breeds",
)
SUB = ("photos", "comments", "blocks", "private")
SKIPPED_COLLECTIONS = ("pendingMeets", "confirmQuota", "pushLimits", "pushTokens")
PROVIDERS = {"google.com": "google", "apple.com": "apple", "password": "email"}


def legacy_user_id(uid: str) -> uuid.UUID:
    return uuid.uuid5(LEGACY_NS, "firebase:" + uid)


# --- the export file's encoding -------------------------------------------------


def encode(v: Any) -> Any:  # noqa: ANN401
    """A Firestore value as plain JSON (timestamps and bytes tagged)."""
    if isinstance(v, dt.datetime):
        if v.tzinfo is None:
            v = v.replace(tzinfo=UTC)
        return {"$t": v.astimezone(UTC).isoformat()}
    if isinstance(v, bytes | bytearray):
        return {"$b": base64.b64encode(bytes(v)).decode()}
    if isinstance(v, dict):
        return {str(k): encode(x) for k, x in v.items()}
    if isinstance(v, list | tuple):
        return [encode(x) for x in v]
    if v is None or isinstance(v, str | int | float | bool):
        return v
    if hasattr(v, "latitude") and hasattr(v, "longitude"):  # GeoPoint
        return {"$g": [v.latitude, v.longitude]}
    if hasattr(v, "path"):  # DocumentReference
        return {"$r": v.path}
    if hasattr(v, "to_map_value"):  # Vector
        return [float(x) for x in v]
    raise TypeError(f"unexpected Firestore value {type(v).__name__}")


def ts(v: Any) -> dt.datetime | None:  # noqa: ANN401
    if isinstance(v, dict) and "$t" in v:
        return dt.datetime.fromisoformat(v["$t"]).astimezone(UTC)
    if isinstance(v, dt.datetime):
        return v if v.tzinfo else v.replace(tzinfo=UTC)
    return None


def blob(v: Any) -> bytes | None:  # noqa: ANN401
    if isinstance(v, dict) and "$b" in v:
        return base64.b64decode(v["$b"])
    if isinstance(v, bytes):
        return v
    return None


def js(v: Any) -> Any:  # noqa: ANN401
    """A value for a jsonb column: timestamps as ISO strings, bytes as base64."""
    if isinstance(v, dict):
        if "$t" in v and len(v) == 1:
            t = ts(v)
            return t.isoformat() if t else None
        if "$b" in v and len(v) == 1:
            return v["$b"]
        return {k: js(x) for k, x in v.items()}
    if isinstance(v, list):
        return [js(x) for x in v]
    return v


def text(v: Any) -> str | None:  # noqa: ANN401
    return v if isinstance(v, str) and v != "" else None


def num(v: Any) -> int | None:  # noqa: ANN401
    return int(v) if isinstance(v, int | float) and not isinstance(v, bool) else None


def f32(v: Any) -> float:  # noqa: ANN401
    return float(struct.unpack("f", struct.pack("f", float(v)))[0])


# --- export (read-only) ---------------------------------------------------------


def export(sa_file: str, out: Path) -> dict[str, int]:
    """Read everything into ``out``. Only reads: ``get``/``stream``/``list_users``."""
    import firebase_admin
    from firebase_admin import auth, credentials, firestore

    app = firebase_admin.initialize_app(credentials.Certificate(sa_file), name="migrate-export")
    db = firestore.client(app)
    cols: dict[str, dict[str, Any]] = {}
    for name in TOP:
        cols[name] = {d.id: encode(d.to_dict()) for d in db.collection(name).stream()}
    for name in SUB:
        got: dict[str, Any] = {}
        for d in db.collection_group(name).stream():
            parent = d.reference.parent.parent
            if parent is None:
                continue
            got[f"{parent.parent.id}/{parent.id}/{d.id}"] = encode(d.to_dict())
        cols[name] = got
    listed: list[dict[str, Any]] = []
    users: list[dict[str, Any]] | None = listed
    auth_error = None
    try:
        for u in auth.list_users(app=app).iterate_all():
            listed.append(
                {
                    "uid": u.uid,
                    "email": u.email,
                    "email_verified": bool(u.email_verified),
                    "disabled": bool(u.disabled),
                    "created": u.user_metadata.creation_timestamp,
                    "claims": u.custom_claims or {},
                    "providers": [
                        {"provider": p.provider_id, "sub": p.uid, "email": p.email}
                        for p in u.provider_data
                    ],
                }
            )
    except Exception as e:  # noqa: BLE001 — a missing IAM grant only loses the identities
        users, auth_error = None, type(e).__name__
    data = {
        "exported_at": dt.datetime.now(UTC).isoformat(),
        "collections": cols,
        "auth": users,
        "auth_error": auth_error,
    }
    out.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(data, f)
    firebase_admin.delete_app(app)
    counts = {k: len(v) for k, v in cols.items()}
    counts["auth"] = -1 if users is None else len(users)
    return counts


# --- the rows -------------------------------------------------------------------


@dataclass(frozen=True)
class Table:
    name: str
    pk: tuple[str, ...]
    cols: tuple[str, ...]


TABLES = {
    t.name: t
    for t in (
        Table("profiles", ("id",), ("id", "display_name", "created_at", "legacy_uid")),
        Table("consents", ("user_id",), ("user_id", "adult_confirmed_at")),
        Table("blocks", ("user_id", "blocked_id"), ("user_id", "blocked_id", "created_at")),
        Table(
            "dogs",
            ("id",),
            (
                "id",
                "name",
                "status",
                "sex",
                "age_band",
                "ear_notch",
                "collar",
                "temperament_tags",
                "notes",
                "area_label",
                "city",
                "home_source",
                "place_source",
                "place_confidence",
                "approx_geohash",
                "breed_label",
                "breed_estimate",
                "kind",
                "photo_base64",
                "nose_print_status",
                "primary_photo_id",
                "key_photo_crop",
                "key_photo_focus",
                "registered_by",
                "created_at",
                "updated_at",
                "archived_at",
                "deleted_at",
                "purge_held_at",
                "deleted_by",
            ),
        ),
        # The trigger that moves dogs.place_evidence here is off during the load.
        Table("dog_place_checks", ("dog_id",), ("dog_id", "evidence")),
        Table(
            "dog_photos",
            ("id",),
            (
                "id",
                "dog_id",
                "type",
                "storage_path",
                "uploaded_by",
                "created_at",
                "updated_at",
                "crop",
                "embedding",
                "embedding_model_id",
                "quality",
            ),
        ),
        Table("map_pins", ("dog_id",), ("dog_id", "cell", "kind", "name", "thumb", "seen_at")),
        Table(
            "comments",
            ("id",),
            ("id", "dog_id", "body", "author_id", "author_name", "created_at", "deleted_at"),
        ),
        Table(
            "reports",
            ("id",),
            (
                "id",
                "target_type",
                "dog_id",
                "comment_id",
                "author_id",
                "body_snapshot",
                "reason",
                "reporter_id",
                "created_at",
                "expire_at",
                "handled_at",
            ),
        ),
        Table("report_alerts", ("report_id",), ("report_id", "sent_at", "expire_at")),
        Table(
            "scans",
            ("id",),
            (
                "id",
                "scanned_by",
                "created_at",
                "photo_path",
                "outcome",
                "matched_dog_id",
                "candidates",
                "band",
            ),
        ),
        Table(
            "scores",
            ("uid",),
            (
                "uid",
                "points",
                "met",
                "added",
                "week_key",
                "week_points",
                "week_met",
                "week_added",
                "name",
                "had_hidden_name",
                "add_day",
                "add_day_count",
                "updated_at",
            ),
        ),
        Table(
            "dog_scores",
            ("dog_id",),
            ("dog_id", "scans", "week_key", "week_scans", "name", "kind", "updated_at"),
        ),
        Table(
            "dog_scan_days",
            ("dog_id", "uid"),
            ("dog_id", "uid", "day", "week", "at", "scan_id", "prev"),
        ),
        Table("meets", ("uid", "dog_id"), ("uid", "dog_id", "at", "week", "first", "scan_id")),
        Table("adds", ("dog_id",), ("dog_id", "uid", "at", "week", "day", "counted")),
        Table(
            "scan_receipts",
            ("scan_id",),
            (
                "scan_id",
                "uid",
                "rows",
                "area",
                "mode",
                "breed_top3",
                "pipeline_version",
                "crop_sha256",
                "top_dog_id",
                "top_score",
                "model_id",
                "created_at",
                "expire_at",
            ),
        ),
        Table(
            "scan_confirmations",
            ("scan_id",),
            (
                "scan_id",
                "dog_id",
                "confirmer_uid",
                "owner_uid",
                "answer",
                "status",
                "crop",
                "scan",
                "pick",
                "training_ok",
                "new_dog_id",
                "created_at",
                "reviewed_by",
                "reviewed_at",
                "learned",
            ),
        ),
        Table("breeds", ("id",), ("id", "data")),
    )
}

# Every column that holds a person (re-keyed by the claim, and given an auth.users row).
USER_COLUMNS = (
    ("profiles", "id"),
    ("consents", "user_id"),
    ("blocks", "user_id"),
    ("blocks", "blocked_id"),
    ("dogs", "registered_by"),
    ("dogs", "deleted_by"),
    ("dog_photos", "uploaded_by"),
    ("comments", "author_id"),
    ("reports", "author_id"),
    ("reports", "reporter_id"),
    ("scans", "scanned_by"),
    ("scores", "uid"),
    ("dog_scan_days", "uid"),
    ("meets", "uid"),
    ("adds", "uid"),
    ("scan_receipts", "uid"),
    ("scan_confirmations", "confirmer_uid"),
    ("scan_confirmations", "owner_uid"),
)


def _camel(snake: str) -> str:
    head, *rest = snake.split("_")
    return head + "".join(w.title() for w in rest)


@dataclass
class Plan:
    rows: dict[str, list[dict[str, Any]]] = field(default_factory=dict)
    users: dict[str, dict[str, Any]] = field(default_factory=dict)  # legacy uid -> auth row spec
    photos: dict[str, bytes] = field(default_factory=dict)  # storage object -> jpeg
    skipped: dict[str, int] = field(default_factory=dict)
    exported_at: dt.datetime = field(default_factory=lambda: dt.datetime.now(UTC))

    def skip(self, why: str) -> None:
        self.skipped[why] = self.skipped.get(why, 0) + 1

    def add(self, table: str, row: dict[str, Any]) -> None:
        cols = TABLES[table].cols
        assert set(row) == set(cols), (table, set(row) ^ set(cols))
        self.rows.setdefault(table, []).append({c: row[c] for c in cols})


def _split(key: str) -> tuple[str, str]:
    """``dogs/<dog>/<photo>`` -> (dog, photo)."""
    _, parent, child = key.split("/", 2)
    return parent, child


def build(data: dict[str, Any]) -> Plan:  # noqa: C901, PLR0912, PLR0915 — one mapping per collection
    """Every row the load will write, and why anything was left out."""
    c: dict[str, dict[str, Any]] = data["collections"]
    plan = Plan(exported_at=ts({"$t": data["exported_at"]}) or dt.datetime.now(UTC))
    when = plan.exported_at
    seen: set[str] = set()

    def u(v: Any) -> uuid.UUID | None:  # noqa: ANN401
        if not isinstance(v, str) or not v:
            return None
        seen.add(v)
        return legacy_user_id(v)

    def camel(doc: dict[str, Any], *names: str) -> dict[str, Any]:
        return {n: doc.get(_camel(n)) for n in names}

    for uid, d in c.get("users", {}).items():
        u(uid)
        name = d.get("displayName")
        if not isinstance(name, str) or not 1 <= len(name.strip()) <= 40:
            plan.skip("profile without a valid display name")
            continue
        plan.add(
            "profiles",
            {
                "id": legacy_user_id(uid),
                "display_name": name,
                "created_at": ts(d.get("createdAt")) or when,
                "legacy_uid": uid,
            },
        )

    for key, d in c.get("private", {}).items():
        uid, doc_id = _split(key)
        if doc_id != "consent" or not key.startswith("users/"):
            continue
        plan.add(
            "consents",
            {"user_id": u(uid), "adult_confirmed_at": ts(d.get("adultConfirmedAt")) or when},
        )

    for key, d in c.get("blocks", {}).items():
        uid, blocked = _split(key)
        if not key.startswith("users/"):
            continue
        plan.add(
            "blocks",
            {
                "user_id": u(uid),
                "blocked_id": u(blocked),
                "created_at": ts(d.get("createdAt")) or when,
            },
        )

    for dog_id, d in c.get("dogs", {}).items():
        made = ts(d.get("createdAt")) or when
        loc = d.get("approxLocation")
        tags = d.get("temperamentTags")
        row = camel(
            d,
            "name",
            "collar",
            "notes",
            "area_label",
            "city",
            "home_source",
            "place_source",
            "place_confidence",
            "breed_label",
            "kind",
            "photo_base64",
            "nose_print_status",
            "primary_photo_id",
        )
        row = {k: text(v) for k, v in row.items()}
        row.update(
            id=dog_id,
            status=d.get("status") or "active",
            sex=d.get("sex") or "unknown",
            age_band=d.get("ageBand") or "unknown",
            ear_notch=d.get("earNotch") or "unsure",
            temperament_tags=[t for t in tags if isinstance(t, str)]
            if isinstance(tags, list)
            else None,
            approx_geohash=text(loc.get("geohash")) if isinstance(loc, dict) else None,
            breed_estimate=js(d.get("breedEstimate")),
            key_photo_crop=js(d.get("keyPhotoCrop")),
            key_photo_focus=js(d.get("keyPhotoFocus")),
            registered_by=u(d.get("registeredBy")),
            created_at=made,
            updated_at=ts(d.get("updatedAt")) or made,
            archived_at=ts(d.get("archivedAt")),
            deleted_at=ts(d.get("deletedAt")),
            purge_held_at=ts(d.get("purgeHeldAt")),
            deleted_by=u(d.get("deletedBy")),
        )
        plan.add("dogs", row)
        if d.get("placeEvidence") is not None:
            plan.add("dog_place_checks", {"dog_id": dog_id, "evidence": js(d["placeEvidence"])})

    for key, d in c.get("photos", {}).items():
        dog_id, pid = _split(key)
        if not key.startswith("dogs/"):
            continue
        if d.get("draft") is True:
            plan.skip("draft photo")
            continue
        jpeg = base64.b64decode(d["inlineData"]) if isinstance(d.get("inlineData"), str) else None
        if jpeg is None:
            plan.skip("photo without inlineData (nothing to copy)")
            continue
        if jpeg[:2] != b"\xff\xd8":
            plan.skip("photo that is not a JPEG")
            continue
        path = f"{dog_id}/{pid}.jpg"
        made = ts(d.get("createdAt")) or when
        emb = d.get("embedding")
        plan.photos[path] = jpeg
        plan.add(
            "dog_photos",
            {
                "id": pid,
                "dog_id": dog_id,
                "type": d.get("type") or "body",
                "storage_path": path,
                "uploaded_by": u(d.get("uploadedBy")),
                "created_at": made,
                "updated_at": made,
                "crop": js(d.get("crop")),
                "embedding": [f32(x) for x in emb] if isinstance(emb, list) and emb else None,
                "embedding_model_id": text(d.get("embeddingModelId")),
                "quality": js(d.get("quality")),
            },
        )

    for dog_id, d in c.get("mapPins", {}).items():
        plan.add(
            "map_pins",
            {
                "dog_id": dog_id,
                "cell": d.get("cell"),
                "kind": d.get("kind"),
                "name": d.get("name"),
                "thumb": text(d.get("thumb")),
                "seen_at": ts(d.get("seenAt")) or when,
            },
        )

    for key, d in c.get("comments", {}).items():
        dog_id, cid = _split(key)
        if not key.startswith("dogs/"):
            continue
        plan.add(
            "comments",
            {
                "id": cid,
                "dog_id": dog_id,
                "body": d.get("body") or "",
                "author_id": u(d.get("authorId")),
                "author_name": d.get("authorName") or "a neighbor",
                "created_at": ts(d.get("createdAt")) or when,
                "deleted_at": ts(d.get("deletedAt")),
            },
        )

    for rid, d in c.get("reports", {}).items():
        made = ts(d.get("createdAt")) or when
        plan.add(
            "reports",
            {
                "id": rid,
                "target_type": d.get("targetType"),
                "dog_id": d.get("dogId"),
                "comment_id": text(d.get("commentId")),
                "author_id": u(d.get("authorId")),
                "body_snapshot": d.get("bodySnapshot") or "",
                "reason": d.get("reason"),
                "reporter_id": u(d.get("reporterId")),
                "created_at": made,
                "expire_at": ts(d.get("expireAt")) or made + dt.timedelta(days=358),
                "handled_at": ts(d.get("handledAt")),
            },
        )

    for rid, d in c.get("reportAlerts", {}).items():
        sent = ts(d.get("sentAt")) or when
        plan.add(
            "report_alerts",
            {
                "report_id": rid,
                "sent_at": sent,
                "expire_at": ts(d.get("expireAt")) or sent + dt.timedelta(days=30),
            },
        )

    for sid, d in c.get("scans", {}).items():
        if not d.get("scannedBy"):
            plan.skip("scan without scannedBy")
            continue
        plan.add(
            "scans",
            {
                "id": sid,
                "scanned_by": u(d.get("scannedBy")),
                "created_at": ts(d.get("createdAt")) or when,
                "photo_path": text(d.get("photoPath")),
                "outcome": text(d.get("outcome")),
                "matched_dog_id": text(d.get("matchedDogId")),
                "candidates": js(d.get("candidates")),
                "band": text(d.get("band")),
            },
        )

    for uid, d in c.get("scores", {}).items():
        row = {
            k: num(v) or 0
            for k, v in camel(
                d,
                "points",
                "met",
                "added",
                "week_points",
                "week_met",
                "week_added",
                "add_day_count",
            ).items()
        }
        hidden = d.get("hadHiddenName")
        row.update(
            uid=u(uid),
            week_key=text(d.get("weekKey")),
            name=text(d.get("name")),
            had_hidden_name=hidden if isinstance(hidden, bool) else None,
            add_day=text(d.get("addDay")),
            updated_at=ts(d.get("updatedAt")) or when,
        )
        plan.add("scores", row)

    for dog_id, d in c.get("dogScores", {}).items():
        plan.add(
            "dog_scores",
            {
                "dog_id": dog_id,
                "scans": num(d.get("scans")) or 0,
                "week_key": text(d.get("weekKey")),
                "week_scans": num(d.get("weekScans")) or 0,
                "name": text(d.get("name")),
                "kind": text(d.get("kind")),
                "updated_at": ts(d.get("updatedAt")) or when,
            },
        )

    for key, d in c.get("dogScanDays", {}).items():
        dog_id, uid = d.get("dogId"), d.get("uid")
        if not dog_id or not uid or not d.get("day") or not d.get("week"):
            plan.skip(f"dogScanDays {key!r} without its fields")
            continue
        prev = d.get("prev")
        plan.add(
            "dog_scan_days",
            {
                "dog_id": dog_id,
                "uid": u(uid),
                "day": d["day"],
                "week": d["week"],
                "at": ts(d.get("at")) or when,
                "scan_id": text(d.get("scanId")),
                "prev": js(prev) if isinstance(prev, dict) else None,
            },
        )

    for _key, d in c.get("meets", {}).items():
        first = d.get("first")
        plan.add(
            "meets",
            {
                "uid": u(d.get("uid")),
                "dog_id": d.get("dogId"),
                "at": ts(d.get("at")) or when,
                "week": text(d.get("week")),
                "first": first is True,
                "scan_id": text(d.get("scanId")),
            },
        )

    for dog_id, d in c.get("adds", {}).items():
        counted = d.get("counted")
        plan.add(
            "adds",
            {
                "dog_id": dog_id,
                "uid": u(d.get("uid")),
                "at": ts(d.get("at")) or when,
                "week": text(d.get("week")),
                "day": text(d.get("day")),
                "counted": counted is not False,
            },
        )

    for sid, d in c.get("scanReceipts", {}).items():
        made = ts(d.get("createdAt")) or when
        top = d.get("topScore")
        plan.add(
            "scan_receipts",
            {
                "scan_id": sid,
                "uid": u(d.get("uid")),
                "rows": js(d.get("rows")) or {},
                "area": js(d.get("area")),
                "mode": text(d.get("mode")),
                "breed_top3": js(d.get("breedTop3")),
                "pipeline_version": text(d.get("pipelineVersion")),
                "crop_sha256": text(d.get("cropSha256")),
                "top_dog_id": text(d.get("topDogId")),
                "top_score": float(top) if isinstance(top, int | float) else None,
                "model_id": text(d.get("modelId")),
                "created_at": made,
                "expire_at": ts(d.get("expireAt")) or made + dt.timedelta(hours=24),
            },
        )

    for sid, d in c.get("scanConfirmations", {}).items():
        ok = d.get("trainingOk")
        reviewer = d.get("reviewedBy")
        plan.add(
            "scan_confirmations",
            {
                "scan_id": sid,
                "dog_id": text(d.get("dogId")),
                "confirmer_uid": u(d.get("confirmerUid")),
                "owner_uid": u(d.get("ownerUid")),
                "answer": d.get("answer"),
                "status": d.get("status"),
                "crop": blob(d.get("crop")),
                "scan": js(d.get("scan")) or {},
                "pick": js(d.get("pick")),
                "training_ok": ok if isinstance(ok, bool) else None,
                "new_dog_id": text(d.get("newDogId")),
                "created_at": ts(d.get("createdAt")) or when,
                "reviewed_by": str(legacy_user_id(reviewer))
                if isinstance(reviewer, str) and reviewer
                else None,
                "reviewed_at": ts(d.get("reviewedAt")),
                "learned": js(d.get("learned")),
            },
        )

    for bid, d in c.get("breeds", {}).items():
        plan.add("breeds", {"id": bid, "data": js(d)})

    _users(plan, data.get("auth"), seen, when)
    _drop_orphans(plan)
    return plan


def _users(
    plan: Plan, auth: list[dict[str, Any]] | None, seen: set[str], when: dt.datetime
) -> None:
    known = {a["uid"]: a for a in auth or []}
    for uid in sorted(seen | set(known)):
        a = known.get(uid)
        idents = []
        email = None
        if a:
            for p in a.get("providers", []):
                prov = PROVIDERS.get(p.get("provider"))
                if prov in ("google", "apple") and p.get("sub"):
                    idents.append({"provider": prov, "sub": p["sub"], "email": p.get("email")})
            if a.get("email") and any(
                p.get("provider") == "password" for p in a.get("providers", [])
            ):
                email = a["email"]
        created = (
            dt.datetime.fromtimestamp(a["created"] / 1000, UTC) if a and a.get("created") else when
        )
        plan.users[uid] = {
            "id": legacy_user_id(uid),
            "email": email or next((i["email"] for i in idents if i.get("email")), None),
            "email_login": email is not None,
            "verified": bool(a and a.get("email_verified")),
            "identities": idents,
            "anonymous": not idents and email is None,
            "claims": {k: v for k, v in (a or {}).get("claims", {}).items() if k == "admin"},
            "created": created,
        }


def auth_from_identitytoolkit(raw: dict[str, Any]) -> list[dict[str, Any]]:
    """A raw Identity Toolkit export (``accounts:batchGet``'s ``users``) in the
    shape ``export`` writes for ``auth``. Used when the export's service account
    could not list users and the Auth export was taken separately
    (``--auth-export``). Password hashes are left behind (``accounts:lookup``
    redacts them), so an email user sets a new password through "Forgot
    password". GoTrue could check them: it reads a ``$fbscrypt$`` hash built
    from ``accounts:batchGet`` and the project's hash config (proved 2026-12-10).
    """
    out = []
    for u in raw.get("users", []):
        claims = u.get("customAttributes")
        out.append(
            {
                "uid": u["localId"],
                "email": u.get("email"),
                "email_verified": bool(u.get("emailVerified")),
                "disabled": bool(u.get("disabled")),
                "created": int(u["createdAt"]) if u.get("createdAt") else None,
                "claims": json.loads(claims) if isinstance(claims, str) and claims else {},
                "providers": [
                    {
                        "provider": p.get("providerId"),
                        "sub": p.get("rawId"),
                        "email": p.get("email"),
                    }
                    for p in u.get("providerUserInfo", [])
                ],
            }
        )
    return out


def _drop_orphans(plan: Plan) -> None:
    """Rows pointing at a dog that is not moving (deleted in Firestore, or never there)."""
    dogs = {r["id"] for r in plan.rows.get("dogs", [])}
    for table, col in (
        ("dog_photos", "dog_id"),
        ("map_pins", "dog_id"),
        ("comments", "dog_id"),
        ("dog_scores", "dog_id"),
        ("meets", "dog_id"),
        ("adds", "dog_id"),
    ):
        rows = plan.rows.get(table, [])
        keep = [r for r in rows if r[col] in dogs]
        for r in rows:
            if r[col] not in dogs:
                plan.skip(f"{table} row of a dog that is not moving")
                if table == "dog_photos":
                    plan.photos.pop(r["storage_path"], None)
        plan.rows[table] = keep


# --- writing ----------------------------------------------------------------------


class ObjectStore(Protocol):
    def upload(self, name: str, data: bytes) -> None: ...


class DirStorage:
    """Storage for a dry run: objects as files under ``root``."""

    def __init__(self, root: Path) -> None:
        self.root = root

    def upload(self, name: str, data: bytes) -> None:
        p = self.root / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)


def canon(v: Any) -> Any:  # noqa: ANN401
    if isinstance(v, dt.datetime):
        return v.astimezone(UTC).isoformat()
    if isinstance(v, bytes | memoryview):
        return bytes(v).hex()
    if isinstance(v, uuid.UUID):
        return str(v)
    if isinstance(v, dict):
        return {k: canon(x) for k, x in v.items()}
    if isinstance(v, list | tuple):
        return [canon(x) for x in v]
    return v


def digest(table: Table, rows: Iterable[dict[str, Any]]) -> str:
    lines = sorted(json.dumps([canon(r[c]) for c in table.cols], sort_keys=True) for r in rows)
    return hashlib.sha256("\n".join(lines).encode()).hexdigest()


_AUTH_EMPTY_TEXT = (
    "confirmation_token",
    "recovery_token",
    "email_change_token_new",
    "email_change_token_current",
    "email_change",
    "phone_change",
    "phone_change_token",
    "reauthentication_token",
)


def _auth_users(cur: Any, plan: Plan) -> None:  # noqa: ANN401
    from psycopg.types.json import Jsonb

    cur.execute(
        "select column_name from information_schema.columns "
        "where table_schema = 'auth' and table_name = 'users'"
    )
    have = {r[0] for r in cur.fetchall()}
    cur.execute("select to_regclass('auth.identities') is not null")
    identities = cur.fetchone()[0]
    for uid, s in plan.users.items():
        providers = [i["provider"] for i in s["identities"]] + (
            ["email"] if s["email_login"] else []
        )
        meta = {
            "provider": providers[0] if providers else "legacy",
            "providers": providers,
            "legacy_uid": uid,
            **s["claims"],
        }
        row = {
            "id": s["id"],
            "email": s["email"],
            "raw_app_meta_data": Jsonb(meta),
            "is_anonymous": s["anonymous"],
            "instance_id": ZERO_INSTANCE,
            "aud": "authenticated",
            "role": "authenticated",
            "raw_user_meta_data": Jsonb({}),
            "created_at": s["created"],
            "updated_at": s["created"],
            "email_confirmed_at": s["created"] if s["email"] and s["verified"] else None,
            # GoTrue scans these as plain strings: NULL breaks every sign-in for
            # the user ("converting NULL to string is unsupported").
            **{c: "" for c in _AUTH_EMPTY_TEXT},
        }
        cols = [c for c in row if c in have]
        cur.execute(
            f"insert into auth.users ({', '.join(cols)}) values ({', '.join(['%s'] * len(cols))}) "  # noqa: S608
            "on conflict (id) do nothing",
            [row[c] for c in cols],
        )
        if not identities:
            continue
        rows = [
            (i["sub"], i["provider"], {"sub": i["sub"], "email": i.get("email")})
            for i in s["identities"]
        ]
        if s["email_login"]:
            rows.append((str(s["id"]), "email", {"sub": str(s["id"]), "email": s["email"]}))
        for sub, prov, data in rows:
            cur.execute(
                "insert into auth.identities (provider_id, user_id, identity_data, provider, "
                "created_at, updated_at) values (%s, %s, %s, %s, %s, %s) "
                "on conflict do nothing",
                (sub, s["id"], Jsonb(data), prov, s["created"], s["created"]),
            )


def _jsonb_columns(cur: Any) -> dict[str, set[str]]:  # noqa: ANN401
    cur.execute(
        "select table_name, column_name from information_schema.columns "
        "where table_schema = 'public' and data_type = 'jsonb'"
    )
    out: dict[str, set[str]] = {}
    for t, c in cur.fetchall():
        out.setdefault(t, set()).add(c)
    return out


def _upsert(cur: Any, table: Table, rows: list[dict[str, Any]], jsonb: set[str]) -> None:  # noqa: ANN401
    from psycopg.types.json import Jsonb

    if not rows:
        return
    cols = table.cols
    rest = [c for c in cols if c not in table.pk]
    sets = ", ".join(f"{c} = excluded.{c}" for c in rest)
    sql = (
        f"insert into public.{table.name} ({', '.join(cols)}) "  # noqa: S608 — names are ours
        f"values ({', '.join(['%s'] * len(cols))}) on conflict ({', '.join(table.pk)}) "
        + (f"do update set {sets}" if rest else "do nothing")
    )
    cur.executemany(
        sql,
        [[Jsonb(r[c]) if c in jsonb and r[c] is not None else r[c] for c in cols] for r in rows],
    )


def orphans(cur: Any) -> list[str]:  # noqa: ANN401
    """Every single-column foreign key in public, checked by hand (the load turned them off)."""
    cur.execute(
        """
        select c.conrelid::regclass::text, a.attname, c.confrelid::regclass::text, fa.attname
        from pg_constraint c
        join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
        join pg_attribute fa on fa.attrelid = c.confrelid and fa.attnum = c.confkey[1]
        where c.contype = 'f' and c.connamespace = 'public'::regnamespace
          and array_length(c.conkey, 1) = 1
        """
    )
    bad = []
    for child, col, parent, pcol in cur.fetchall():
        cur.execute(
            f"select count(*) from {child} x where x.{col} is not null and not exists "  # noqa: S608
            f"(select 1 from {parent} p where p.{pcol} = x.{col})"
        )
        n = cur.fetchone()[0]
        if n:
            bad.append(f"{child}.{col} -> {parent}: {n}")
    return bad


def check(cur: Any, plan: Plan) -> dict[str, dict[str, Any]]:  # noqa: ANN401
    """Per table: rows meant, rows found among them, hashes, and extra rows in the table."""
    out = {}
    for name, table in TABLES.items():
        meant = plan.rows.get(name, [])
        # real[] read as float8[]: exact at any extra_float_digits (hosted runs with 0, 6 digits)
        cols = ", ".join(f"{c}::float8[] as {c}" if c == "embedding" else c for c in table.cols)
        cur.execute(f"select {cols} from public.{name}")  # noqa: S608
        found = [dict(zip(table.cols, r, strict=True)) for r in cur.fetchall()]
        for r in found:  # real[] comes back as float8 text: compare at float32
            if r.get("embedding"):
                r["embedding"] = [f32(x) for x in r["embedding"]]
        keys = {tuple(canon(r[k]) for k in table.pk) for r in meant}
        mine = [r for r in found if tuple(canon(r[k]) for k in table.pk) in keys]
        want, got = digest(table, meant), digest(table, mine)
        out[name] = {
            "meant": len(meant),
            "found": len(mine),
            "extra": len(found) - len(mine),
            "ok": len(mine) == len(meant) and want == got,
            "sha": want[:12],
        }
    return out


class LoadError(RuntimeError):
    pass


def load(conn: Any, storage: ObjectStore, plan: Plan) -> dict[str, Any]:  # noqa: ANN401
    """Photos first (rows never point at a missing object), then one transaction."""
    for name, jpeg in sorted(plan.photos.items()):
        storage.upload(name, jpeg)
    with conn.transaction(), conn.cursor() as cur:
        cur.execute("set local session_replication_role = replica")
        _auth_users(cur, plan)
        jsonb = _jsonb_columns(cur)
        for name, table in TABLES.items():
            _upsert(cur, table, plan.rows.get(name, []), jsonb.get(name, set()))
        bad = orphans(cur)
        result = check(cur, plan)
        failed = [t for t, r in result.items() if not r["ok"]]
        if bad or failed:
            raise LoadError(f"rolled back: orphans {bad}, mismatched {failed}")
    return {
        "tables": result,
        "users": len(plan.users),
        "photos": len(plan.photos),
        "skipped": plan.skipped,
    }


def verify(conn: Any, plan: Plan) -> dict[str, Any]:  # noqa: ANN401
    with conn.transaction(), conn.cursor() as cur:
        return {"tables": check(cur, plan), "orphans": orphans(cur)}


# --- the command line -------------------------------------------------------------


def _dsn(args: argparse.Namespace) -> str:
    if args.dsn_env:
        return os.environ[args.dsn_env]
    from app.admin.supa.db import read_secret

    return read_secret(args.dsn_file, "--dsn-file")


def _storage(args: argparse.Namespace) -> ObjectStore:
    if args.storage_dir:
        return DirStorage(Path(args.storage_dir))
    from app.admin.supa.storage import Storage

    return Storage.from_settings(args.supabase_url, args.service_key_file)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="python -m app.admin.supa.migrate")
    sub = ap.add_subparsers(dest="cmd", required=True)
    e = sub.add_parser("export", help="read Firestore (read-only) into a JSON file, mode 600")
    e.add_argument("--sa", required=True, help="Firebase service-account file")
    e.add_argument("--out", required=True)
    for name in ("load", "verify", "plan"):
        p = sub.add_parser(name)
        p.add_argument("--in", dest="src", required=True)
        p.add_argument(
            "--auth-export",
            help="the Firebase Auth export (Identity Toolkit batchGet JSON), used in "
            "place of the export's own auth list",
        )
        p.add_argument("--dsn-file")
        p.add_argument("--dsn-env", help="take the DSN from this environment variable instead")
        p.add_argument("--storage-dir", help="dry run: photos to this folder, not Storage")
        p.add_argument("--supabase-url", default=os.environ.get("SUPABASE_URL", ""))
        p.add_argument(
            "--service-key-file", default=os.environ.get("SUPABASE_SERVICE_KEY_FILE", "")
        )
    args = ap.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    if args.cmd == "export":
        print(json.dumps(export(args.sa, Path(args.out))))
        return 0
    data = json.loads(Path(args.src).read_text())
    if args.auth_export:
        data["auth"] = auth_from_identitytoolkit(json.loads(Path(args.auth_export).read_text()))
    plan = build(data)
    if args.cmd == "plan":
        print(
            json.dumps(
                {
                    "rows": {t: len(r) for t, r in plan.rows.items()},
                    "users": len(plan.users),
                    "identities": {
                        prov: sum(
                            1
                            for u in plan.users.values()
                            for i in u["identities"]
                            if i["provider"] == prov
                        )
                        for prov in ("apple", "google")
                    }
                    | {"email": sum(1 for u in plan.users.values() if u["email_login"])},
                    "photos": len(plan.photos),
                    "skipped": plan.skipped,
                },
                indent=1,
            )
        )
        return 0
    import psycopg

    with psycopg.connect(_dsn(args)) as conn:
        out = load(conn, _storage(args), plan) if args.cmd == "load" else verify(conn, plan)
    print(json.dumps(out, indent=1, default=str))
    ok = all(r["ok"] for r in out["tables"].values()) and not out.get("orphans")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

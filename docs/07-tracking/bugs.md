# Bug Registry

> **Purpose:** Registry of every known defect — symptom, severity, status, and resolution — the project's single bug tracker.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Bug row template](../00-meta/templates/template-bug.md) · [Testing Strategy](../04-engineering/testing-strategy.md)

Severity scale and row format are defined in the [template](../00-meta/templates/template-bug.md) (S1 = core loop broken, fix before anything · S2 = feature broken, fix within milestone · S3 = papercut). Every resolved S1/S2 requires a regression test. Statuses: `Open`, `Resolved`, `Won't-fix (reason)`. Bugs found during a session are filed in that session ([placement table](../00-meta/documentation-architecture.md#6-placement-table--where-does-x-go)).

## Bugs

| ID | Symptom | Sev | Status | Area | Found | Resolution |
|---|---|---|---|---|---|---|
| BUG-001 | AI service Cloud Run container fails to boot: `rebuild_index()` runs a Firestore collection-group query (`photos` × `embeddingModelId`) with no matching index declared in `firestore.indexes.json` — `FailedPrecondition` on every boot | S1 | Resolved | ai-service/backend | 2026-07-23 | Added `fieldOverrides` entries for `photos.embeddingModelId` and `photos.type` (the latter used by `backfill_embeddings.py`, same gap) to `firestore.indexes.json`; deployed to both projects. First real Cloud Run deploy this project has had (prior attempts were billing-blocked), so this code path had never run against real Firestore before |

| BUG-002 | Scanning a registered dog on a real device showed "Something went wrong" instead of a helpful message — the AI service correctly returned `422 NO_DOG_DETECTED`/`LOW_QUALITY` (quality gate honestly rejecting the photo), but `AiClient` treated any non-200 response as a hard failure | S2 | Resolved | app (ai_client) | 2026-07-25 | Added a `ScanOutcome.rejected` result path that parses the api-spec.md error envelope and shows reason-specific copy ("No dog found" / "A little blurry" / "Too far away") instead of throwing. Also added while investigating: bounded `503 WARMING_UP` retry (cold start) and one-shot `401` token refresh, both of which would have hit the same generic-error path |

Next available ID: **BUG-003**.

## Details

### BUG-001

- **Repro:** Deploy `ai-service` to Cloud Run with `STUB_PIPELINE=false` against any fresh Firestore project and no `photos` collection-group index; the app's startup lifespan calls `build_pipeline` → `rebuild_index` → `iter_active_embeddings`, which runs `collection_group("photos").where(embeddingModelId == ...)`. Firestore rejects collection-group queries without an explicit index, even for a single equality filter.
- **Expected / actual:** Expected the container to boot with an empty index (0 registered dogs). Actual: unhandled `FailedPrecondition` during the FastAPI lifespan startup, container never opens its port, Cloud Run health check times out and rolls back the revision.
- **Notes:** No regression test added — this is infra config (`firestore.indexes.json`), not app code; `firebase deploy --only firestore:indexes` deploying an empty/incomplete `fieldOverrides: []` is the actual failure mode, and there's no automated check that the declared indexes cover every collection-group query in `app/admin/firebase.py`. Worth a lint/test pass over that mapping if this recurs.
- **Fix:** `firestore.indexes.json` — two `fieldOverrides` entries (`embeddingModelId`, `type`), both `ASCENDING` / `COLLECTION_GROUP` scope. Verified by successful `pawid-ai-dev` deploy + a live `/v1/analyze` call through the public URL, 2026-07-23.

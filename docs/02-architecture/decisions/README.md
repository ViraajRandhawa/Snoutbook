# Architecture Decision Records — Index

> **Purpose:** Pointer index of every ADR; the reasoning lives in the ADRs themselves.
> **Class:** Derived · **Status:** Active
> **Up:** [Index](../../INDEX.md) · **Related:** [Decision Log](../../07-tracking/decision-log.md) · [ADR Template](../../00-meta/templates/template-adr.md)

Rules: ADRs are numbered sequentially and immutable once Accepted — supersede, never edit. Every ADR also gets a line in the [Decision Log](../../07-tracking/decision-log.md). New ADRs start from the [template](../../00-meta/templates/template-adr.md) and are added here.

| ADR | Decision | Status |
|---|---|---|
| [ADR-0001](ADR-0001-docs-as-code-development-os.md) | Development OS lives in-repo as Markdown, including all tracking | Accepted |
| [ADR-0002](ADR-0002-monorepo.md) | Single repository for app, AI service, and docs | Accepted |
| [ADR-0003](ADR-0003-flutter.md) | Flutter for the mobile app (dev/test workflow amended by [ADR-0017](ADR-0017-ios-first-testing.md)) | Accepted |
| [ADR-0004](ADR-0004-firebase-backend.md) | Firebase as the entire backend; no Cloud Functions in V1 | Accepted |
| [ADR-0005](ADR-0005-standalone-ai-service.md) | Standalone Python/FastAPI AI service | Accepted |
| [ADR-0006](ADR-0006-pretrained-models-only.md) | Pretrained models only — no custom training in V1 | Accepted |
| [ADR-0007](ADR-0007-faiss-firestore-canonical.md) | FAISS in-process; Firestore is the canonical embedding store | Accepted |
| [ADR-0008](ADR-0008-soft-candidate-filtering.md) | Breed & coarse location are soft ranking signals, never hard filters (a confident pure-breed disagreement removes, [ADR-0035](ADR-0035-breed-gate-show-floor.md)) | Accepted |
| [ADR-0009](ADR-0009-nose-print-capture-now.md) | Nose prints: capture and store now, match later | Superseded by [ADR-0022](ADR-0022-drop-nose-print-capture.md) (capture dropped; stored data stays) |
| [ADR-0010](ADR-0010-confidence-bands.md) | Three confidence bands decide scan UX; service owns the policy (`low`-band payload amended by [ADR-0020](ADR-0020-scan-always-surfaces-closest-dog.md)) | Accepted |
| [ADR-0011](ADR-0011-curated-breed-knowledge.md) | Breed knowledge is curated static content — no RAG in V1 | Accepted |
| [ADR-0012](ADR-0012-public-read-dog-profiles.md) | Dog profiles public-read; registrants minimally exposed | Accepted |
| [ADR-0013](ADR-0013-cloud-run-hosting.md) | AI service on Cloud Run (CPU, scale-to-zero) | Accepted |
| [ADR-0014](ADR-0014-client-side-image-compression.md) | Images resized/compressed/EXIF-stripped on-device before upload | Accepted |
| [ADR-0015](ADR-0015-versioning-scheme.md) | Versioning: app semver · API /v1 · model registry IDs · milestone tags | Accepted |
| [ADR-0016](ADR-0016-riverpod-state-management.md) | Flutter state management: Riverpod | Accepted (confirmed at M0, F001-T3) |
| [ADR-0017](ADR-0017-ios-first-testing.md) | iOS-first development testing, built on a Mac (dev on Windows); amends ADR-0003 workflow | Accepted |
| [ADR-0018](ADR-0018-paw-pack-chats-in-v1.md) | Paw Pack Chats (breed chat rooms) enter V1; community dog directory removed; amends [Principle 1](../../01-product/product-principles.md#1-identity-not-social) | Superseded by [ADR-0021](ADR-0021-dog-comments-replace-chat.md) (chat only; the directory removal stands) |
| [ADR-0019](ADR-0019-background-normalized-banding.md) | Confidence bands read the top score against the field, not a fixed number; extends [ADR-0010](ADR-0010-confidence-bands.md) | Accepted |
| [ADR-0020](ADR-0020-scan-always-surfaces-closest-dog.md) | Scans always surface the closest dog; `low` band hedges instead of dead-ending; amends [ADR-0010](ADR-0010-confidence-bands.md)'s payload (rows under 0.55 no longer shown, [ADR-0035](ADR-0035-breed-gate-show-floor.md)) | Accepted |
| [ADR-0021](ADR-0021-dog-comments-replace-chat.md) | Comments on dog profiles replace Paw Pack Chats; moderation floor for guideline 1.2; supersedes [ADR-0018](ADR-0018-paw-pack-chats-in-v1.md) | Accepted |
| [ADR-0022](ADR-0022-drop-nose-print-capture.md) | Stop collecting nose prints; scan frames the whole dog; stored nose data left alone; supersedes [ADR-0009](ADR-0009-nose-print-capture-now.md) | Accepted |
| [ADR-0023](ADR-0023-dog-map-pins.md) | Dog map: separate `mapPins` collection; street dogs at geohash-7 (~150 m) for 28 days, pets at geohash-6 (~1 km) only by opt-in; your own location never leaves the phone (precision superseded by ADR-0033) | Accepted |
| [ADR-0024](ADR-0024-ai-on-modal-photos-inline.md) | AI service on Modal (one container, hourly spend guard, card never charged); photos inline in Firestore while Storage is down | Accepted |
| [ADR-0025](ADR-0025-on-device-dog-check.md) | The phone finds the dog first (Apple Vision: dog, size, blur, face point); scans skip the server detector with a checked client box; indexing always runs the server detector | Proposed |
| [ADR-0026](ADR-0026-map-v2-picker-clusters.md) | Map v2: location picker on the phone geocoder (cell out, exact point stays), photo pins clustered at every zoom from ≤6 cached prefix queries, profile in a sheet over the map | Accepted |
| [ADR-0027](ADR-0027-archived-dog-purge.md) | A dog its owner removed is deleted for good 30 days later by a daily Modal job (Admin SDK); comments under an open report, and a dog with one, are held (tombstone); dry run until `PURGE_LIVE` | Superseded by [ADR-0030](ADR-0030-delete-for-good-and-archive.md) |
| [ADR-0028](ADR-0028-dog-walk-and-lasting-pins.md) | Dog walk: up to 10 street dogs ordered exactly on the phone (Held-Karp), drawn as a paw-stamp trail, turns handed to Apple Maps (no free routing allows apps); street pins no longer expire (supersedes ADR-0023's 28 days) | Accepted |
| [ADR-0029](ADR-0029-scan-area-breed-first.md) | A scan searches dogs in its area and of a compatible breed first (ordering only, never a `high`), archived dogs never match, a gallery photo sends its own EXIF cell or none | Proposed |
| [ADR-0030](ADR-0030-delete-for-good-and-archive.md) | Archive hides a dog from everyone but its owner (rules) and is kept until restored; Delete for good goes through `DELETE /v1/dogs/{dogId}` at once (index first, then Admin SDK); open reports still hold evidence; supersedes [ADR-0027](ADR-0027-archived-dog-purge.md), amends [ADR-0012](ADR-0012-public-read-dog-profiles.md) | Accepted |
| [ADR-0031](ADR-0031-pack-board.md) | The pack board: meets (confident camera scans of someone else's dog, under 0.97) and adds written only by the AI service; weekly numbers on each score; nightly recount drops archived and deleted dogs; names hidden by default | Accepted |
| [ADR-0032](ADR-0032-ai-service-on-berry.md) | The AI service runs on berry first, Modal as the fallback (Pi first with a short timeout, cached health check); both are Firestore caches kept in step by a realtime listener; the Pi sheds load with a 503 when Minecraft needs the CPU; exposed only through the existing tunnel at `ai.snoutbook.in`; its own dev service-account key | Accepted |
| [ADR-0033](ADR-0033-centred-pin-area.md) | A dog's pin is the spot its person chose, stored as geohash-8 (~38 × 19 m) for both kinds (legacy 7/6 still accepted), drawn at its centre with a 200 m circle in the picker and on the map from zoom 14 (supersedes ADR-0023's precision) | Accepted (point 4 superseded by [ADR-0048](ADR-0048-100m-circle.md)) |
| [ADR-0034](ADR-0034-scans-first-on-berry.md) | Scans come first on berry, Minecraft included, except while someone streams on Jellyfin: four cores, weight 4096, breed and embed side by side when nobody streams, two threads one stage at a time while someone does; the safety-net rebuild leaves the scan path; flip views in one batch (supersedes ADR-0032 § (c) CPU limits and the players shed rule) | Accepted |
| [ADR-0035](ADR-0035-breed-gate-show-floor.md) | A confident pure-breed disagreement (both top-1 ≥ 0.60, top-3 overlap < 0.25, cosine < 0.80) removes the candidate, Indie/mixed never gated; rows under 0.55 are not shown; a dog registered twice is one row (amends ADR-0008, supersedes ADR-0020's low-band candidates) | Accepted |
| [ADR-0036](ADR-0036-scan-confirmations.md) | A confirmed scan becomes a reference photo: `scanConfirmations/{scanId}` checked against a service-written `scanReceipts` record; owner "yes" counts at once, anyone else's waits for review (reviewer and owner read amended by [ADR-0037](ADR-0037-confirmations-admin-review.md)); ≤ 20 learned photos per dog, duplicates (≥ 0.97) skipped; pending auto-rejected after 30 days | Accepted |
| [ADR-0037](ADR-0037-confirmations-admin-review.md) | Only the admin reviews other people's scan confirmations; only the sender and the admin read or delete one, so the owner never sees who confirmed | Accepted |
| [ADR-0038](ADR-0038-pick-the-dog.md) | A `pick=1` scan returns the dogs of its 9 geohash-5 cells (`areaScores`, cap 200, no floor, no breed gate) and the person's pick or "none" is stored, always for review; supersedes parts of ADR-0020/0029/0035/0036 for such scans | Accepted |
| [ADR-0039](ADR-0039-teaching-opt-in.md) | A pick is learned or used as a label only with the person's own `trainingOk: true` (off by default, fixed at create); without it the approval must remove the crop; supersedes parts of ADR-0036/0038 | Accepted |
| [ADR-0040](ADR-0040-answers-without-opt-in.md) | A "yes" without the opt-in teaches only if it was approved and learned before a fixed cutoff; its crop goes on approval; the expiry job is its own Modal app; supersedes ADR-0036 § 4 for plain answers and ADR-0039's last paragraph | Accepted |
| [ADR-0041](ADR-0041-cutoff-set-before-deploy.md) | The teaching cutoff is set just before the deploy; a deploy with it unset or in the future is refused; supersedes ADR-0040 § 2 in part | Accepted |
| [ADR-0042](ADR-0042-teaching-on-by-default.md) | The teaching switch starts on, with an opt-out that covers later picks only; supersedes ADR-0039's "off by default"; `trainingOk` and the rules are unchanged | Accepted |
| [ADR-0043](ADR-0043-account-leftovers.md) | After an account deletion the upkeep job clears `uploadedBy` on its photos and its ids in settled reports; reports go after 358 days | Accepted |

| [ADR-0044](ADR-0044-area-quiz-dog-board-push.md) | A `pick=2` scan ranks nothing (area dogs unscored, the app sorts by distance); a pick is a meet and one dog-board count per person per dog per day; every name shows (`hadHiddenName` once); FCM pushes from the AI service by geohash-5 topic and to owners; supersedes ADR-0038 §§ 1–2 for such scans and ADR-0031's hidden names | Accepted |
| [ADR-0045](ADR-0045-early-photo-upload.md) | Registration photos are written as drafts the moment they are picked; nobody reads a draft, the AI never indexes one, Register clears the mark in the dog's batch, leaving deletes them, the upkeep job after a day | Accepted |

| [ADR-0046](ADR-0046-no-draft-under-a-public-dog.md) | Register deletes the drafts of removed photos in the dog's batch (the rules allow deleting one already gone, registrant only), and every app reader skips drafts; amends ADR-0045 point 2 | Accepted |
| [ADR-0047](ADR-0047-place-trust.md) | A dog's place records its source (`here`, `photo`, `pinned`, `typed`, `upload`, `conflict`) and a matching confidence; the phone judges, one inline question settles a conflict, and only a ~4.9 km cell of a losing clue is kept | Accepted |
| [ADR-0048](ADR-0048-100m-circle.md) | The circle around a pin is 100 m (was 200 m); the pin stays geohash-8; supersedes ADR-0033 point 4 | Accepted |
| [ADR-0051](ADR-0051-signed-out-read-only.md) | Signed out: browse map, dogs, comments and boards read-only; writing and scanning open a sign-up sheet | Accepted |
| [ADR-0050](ADR-0050-no-guests-one-account.md) | No guest sign-in; sign-ins that share a verified email are one account, with email confirmation on and the email links on snoutbook.in | Accepted |
| [ADR-0052](ADR-0052-photo-safety.md) | Only berry writes dog photos, through an explicit-photo filter (refuse ≥ 0.85, hold ≥ 0.25); photos can be reported, and 3 reports or one trusted reviewer hide one until reviewed | Accepted |
| [ADR-0053](ADR-0053-modal-fallback-on-supabase.md) | Modal runs `BACKEND=supabase` and is berry's fallback for Supabase builds, photo writes included; a berry timer vpings when the spend guard stops it | Accepted |
| [ADR-0054](ADR-0054-shed-on-own-cpu-wait.md) | berry sheds scans on the AI container's own CPU wait (cgroup `cpu.pressure` `some avg10` > 40 %); the load average is only a backstop at 16, since niced heavy-run work lifts it without slowing scans | Proposed |
| [ADR-0055](ADR-0055-shed-on-own-memory-wait.md) | berry sheds scans on the AI container's own memory wait (cgroup `memory.pressure` > 10 %); the host's reading is only a backstop at 40 % | Proposed |
| [ADR-0049](ADR-0049-supabase.md) | Move the backend from Firebase to one Supabase project on the free plan: Postgres with RLS and SECURITY DEFINER functions for batches, photos in a capped Storage bucket, Supabase Auth, pg_cron upkeep, APNs push; behind switches until cutover | Proposed |

Next available number: **ADR-0055** (ADR-0051 is taken by #96, signed-out read).

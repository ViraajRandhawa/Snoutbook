# Devlog 2026-07-27-002: A dedicated bug hunt — sixteen findings, two of them S1

> **Purpose:** Records development session 002 of 2026-07-27.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [bugs.md](../bugs.md) BUG-009…BUG-024 · [ADR-0007](../../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md) · [ADR-0020](../../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md) · [R-004](../risks.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-27 |
| **Session objective** | Find as many real bugs as possible across the whole codebase — static reading *plus* live testing on a simulator and against the deployed service. Fixing deliberately out of scope |
| **Time spent** | ~3h |
| **Overall project progress** | Unchanged by design — this session added no features and fixed nothing. M0 done (`v0.0.1`); M1 code-complete; M2 machinery complete and measured |
| **Confidence level** | **High** on everything filed: every S1/S2 finding was reproduced against the live service or the real models, not inferred from reading. The five that could be captured as executable proofs are in `ai-service/tests/test_bughunt_poc.py` and pass today. **Explicitly not verified:** BUG-010's multi-instance half (would need concurrent load to force a second instance), and none of the S3 rows were reproduced live — they are code-reading findings with file:line |

## Tasks completed

- **Sixteen bugs filed**, [BUG-009 … BUG-024](../bugs.md) — two S1, three S2, eleven S3. Full repro + impact + fix sketch written for BUG-009…BUG-014.
- **Five executable proofs** added as `ai-service/tests/test_bughunt_poc.py`. They assert **current, buggy** behaviour on purpose, so they go red the moment each bug is fixed — that redness is the signal to delete the file.
- **`app/integration_test/`** — three live harnesses that drive the real app on a simulator against live Firebase + the deployed AI service.
- **The ADR-0020 verification gap from session 001 is closed** (below).
- Cleaned up after live testing: the test dog written during the session was deleted from Firestore and Storage.

## What was actually exercised

Not a code review. Both gates were run green first (`flutter analyze` clean, `flutter test` 63/63, `pytest` 72/72, `ruff` clean) to establish that **every finding below is invisible to the existing suites** — then:

- The real app built and run on an iOS 26 simulator (iPhone 17), driven through the **full registration wizard** via `integration_test` with the capture provider overridden to inject fixture photos.
- **Live scans** of registered dogs, unregistered dogs, and a synthetic non-dog image, through the app's own `AiClient` against the deployed service.
- **Live HTTP probes** of `/v1/analyze` and both `/v1/dogs/…/index` routes with a throwaway anonymous token.
- **Real models run locally** (`ssdlite-mnv3-v1` + `dinov2-s-v2` in the Mac venv) to measure cross-photo similarity and capture-path divergence.
- The live Firestore/Storage state read directly and compared against `/v1/healthz`.

## Headline findings

- **[BUG-009](../bugs.md#bug-009) (S1) — the AI service's index endpoints have no authorization.** `_uid` is bound purely to force the auth dependency to run, then discarded. Confirmed in production with an anonymous account owning nothing: another user's dog returns **404, not 403** (so the request reached the Storage fetch), `storagePath` accepts `../../../etc/passwd` verbatim, and `DELETE` returns `200 {"removed":true}`. Because `FirebaseAdminStore` uses the Admin SDK with `set(merge=True)`, this is also a **write primitive that bypasses `firestore.rules` entirely**, including creating documents for dogs that don't exist. Authentication works; authorization was never written.
- **[BUG-010](../bugs.md#bug-010) (S1) — the FAISS index is per-instance and never reconciled, with `maxScale=10`.** Proven the blunt way: registered a dog, deleted it completely from Firestore *and* Storage, and the service still answered `band: high` for it with `indexSize` stuck at 5. The ghost match self-corrects on restart; the inverse does not — a dog registered against one instance is invisible to scans served by the other nine until they cold-start. That would present as *flaky recognition*, the symptom most likely to be blamed on the embedder.
- **[BUG-011](../bugs.md#bug-011) (S2) — a registered dog is permanently unsearchable and nothing says so.** `dogs/EkZ1DAvg8xquYDmSRnN8` ("Fofo", 2026-07-25) has five photo docs, all `inlineData`, none embedded. `backfill_embeddings.py` — the documented safety net — skips them with a bare `continue`.
- **[BUG-012](../bugs.md#bug-012) / [BUG-013](../bugs.md#bug-013) (S2) — the soft weights break two contracts at once.** A same-cell geo bonus pushes `score` to **1.0592** (spec says 0..1; the app renders "100% match"), and it pushed an **unregistered** Labrador from 0.5541 to 0.6141 — across `band_mid` — so the app said *"Possible match — this might be someone we know"* about a dog that has never been registered.

## Features progressed

None. No feature code was written or changed; this session's whole output is the registry, the proofs, and the harnesses.

**F-011 note:** the session-001 devlog listed "scan an unregistered dog on a device" as the one thing it could not verify. **Done, and it passes** — through the app's real `AiClient`, unregistered dogs return `ScanOutcome.weak` / band `low` at scores 0.118 and 0.162, rendering ADR-0020's "Closest we know · N% similar" card with the register CTA. AC7 is now field-confirmed rather than unit-tested only.

**TD-005 note:** that row says "no app integration tests until M3 (F-011-T9)". `integration_test` is now wired and three harnesses exist — but as a *bug-hunting instrument*, not as the F-011-T9 deliverable. It does not repay TD-005 (see Technical debt below).

## Architecture changes

None made. Two are now **implied and left to the fixing session**, both recorded in the bug entries rather than pre-decided here:

- **[ADR-0007](../../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md) needs an amendment either way (BUG-010).** It makes Firestore canonical and the index derived, which is right and is exactly what isn't maintained. Worth checking whether it silently assumed a single instance — if so, Cloud Run's default autoscaling broke an unstated premise.
- **`confidence-and-matching.md` needs one new normative line (BUG-013):** *no soft signal may ever move a candidate across a band boundary.* Today's stated bound ("can move a candidate one rung, never manufacture a match") is not the same guarantee, because at a boundary one rung **is** the manufactured match.

## Files modified

- `docs/07-tracking/bugs.md` — BUG-009…BUG-024 + Details for 009–014
- `docs/07-tracking/tech-debt.md`, `risks.md`, `dashboard.md`, `decision-log.md`, devlog index — this session
- `ai-service/tests/test_bughunt_poc.py` (new, temporary)
- `app/integration_test/{live_bughunt,live_register,live_repo}_test.dart` (new, temporary), `app/pubspec.yaml` + `pubspec.lock` (`integration_test` dev dep)

## Problems encountered → solutions

- **Problem:** no `idb`/`cliclick` on the box, so the simulator couldn't be tapped directly. → **Solution:** drove the real app through `integration_test` instead, overriding `imageCaptureProvider` to inject fixture bytes. Better than tapping — it exercises the real widget tree *and* is reproducible.
- **Problem:** the register wizard appeared to hang forever on "Registering…". → **Solution:** *not a bug.* `tester.pump()` doesn't drive real network I/O. Re-ran the same path awaiting `registerDog()` directly: **19.8 s**, correct dog, both photos embedded, `indexSize` 3 → 5. Worth recording as a near-miss — it looked exactly like an S1 and would have been filed as one without the second measurement.
- **Problem:** the first capture-path divergence measurement used a source already ≤1024 px, which understates the effect being tested. → **Solution:** re-measured on genuine 3840×2880 / 1500×1000 sources. Result **0.995–0.999**, an order of magnitude too small to flip a band — so BUG-014 was filed S3 with the measurement, not S1 as first suspected.
- **Problem:** probing BUG-009 meant calling write endpoints on production. → **Solution:** used non-existent `storagePath`s and `photoId`s throughout, so every probe proved the authorization gap while provably writing and deleting nothing. The one real write (the test dog) was cleaned up.

## Architectural decisions

None. Fix strategies are sketched in the bug entries as *options with trade-offs*, deliberately not decided — each one (especially BUG-010's and BUG-012's) is a real design choice that belongs to the session that fixes it.

## Lessons learned

- **Green gates measured nothing that mattered here.** 135 tests across both suites passed before, during, and after; not one covers authorization, cross-instance state, index/source-of-truth drift, or the 0..1 score contract. Every finding came from running the system, and the two S1s came from asking the system a question no unit test can ask — *what does the deployed thing do for a stranger?*
- **The "inert" argument in one registry entry was invalidated by a finding in another.** TD-STORAGE-RULES reasons that a stray Storage upload is harmless because creating the pointing Firestore doc is registrant-gated. BUG-009 is precisely the path that creates that doc without touching rules. Two registries each holding half of a security argument is how a gap survives review — the entries now cross-reference.
- **Two hypotheses were wrong, and measuring beat both.** The capture-path divergence looked like BUG-007 recurring (it isn't — 0.998); the base64 hero photo looked like a Firestore 1 MiB risk (it isn't — the picker's 1024/q70 cap keeps real photos ~90 KB, and rules already cap the field). This project's own standing rule — *on any accuracy complaint, get a real photo and measure* — earned its keep twice in one session, in the direction of **downgrading** findings.
- **A near-miss is worth the same write-up as a bug.** "Registering… hangs forever" was a test-harness artifact. Recording it stops the next session from re-finding and re-filing it.

## Technical debt

- **Created:** two temporary artifacts, both deliberate and both self-deleting by design. `ai-service/tests/test_bughunt_poc.py` asserts buggy behaviour and turns red on fix (that is its stop signal — delete it then, don't "fix" it). `app/integration_test/` hardcodes macOS scratchpad fixture paths and needs live Firebase, so **it will not run on the Windows box** — it is a Mac-only instrument, consistent with [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md).
- **Reduced:** none.
- **Unchanged:** [TD-003](../tech-debt.md) — but see [R-004](../risks.md): BUG-013 is independent corroboration from a new direction. [TD-005](../tech-debt.md) is **not** repaid — `integration_test` is now wired, but F-011-T9's actual deliverable (the two state-machine flows as a maintained suite) does not exist.
- **[TD-STORAGE-RULES](../tech-debt.md) — no severity change, but its reasoning now has a hole**, noted on the row. Fix it together with BUG-009.

## Current blockers

- **BUG-009 and BUG-010 both block trusting the pilot**, for different reasons: one lets any signed-in user rewrite who a dog is, the other makes recognition non-deterministic under autoscaling. Both should land before real street dogs are registered, because both corrupt exactly the data `field-v1` is meant to produce.
- **`field-v1` still does not exist.** Unchanged.
- Storage rules still have no automated test suite (unchanged; the emulator needs a JDK, which the Mac now has and the Windows box does not).

## Next recommended actions

1. **Fix BUG-009 first** — smallest diff, largest risk removed. Ownership check on both index routes, plus derive `storagePath` server-side from the two path parameters instead of trusting the body (an api-spec.md change). `test_bughunt_poc.py`'s first two tests flip to red when it's done.
2. **Decide BUG-010's shape.** `--max-instances 1` is a one-flag stopgap that makes today's design sound at pilot scale and costs nothing real; the durable fix is an ADR-0007 amendment. Don't ship the stopgap without writing down that it *is* one.
3. **Fix BUG-012 + BUG-013 together** — they're one decision (rank on the adjusted score, report and band on the raw cosine) and it resolves both, plus the vacuous-margin edge in BUG-020.

## Open questions raised

- **Should `score` in the API be the similarity or the ranking score?** They are currently the same field and cannot be — one must be shown to a user as a percentage, the other must carry ranking bonuses. Splitting them is an api-spec.md change and touches the app's rendering; fusing them permanently means clamping and accepting that a location bonus inflates a displayed "match" percentage.
- **What is the invariant that should have caught BUG-011?** "Every active dog has ≥ 1 indexed vector" is cheap to assert and would have surfaced it the day it happened. Where does it live — `/v1/healthz`, an admin counter, or a gate script? Unowned today, which is why a whole dog sat unsearchable for two days without a signal.
- **Does ADR-0007 assume a single service instance?** If yes, that premise is now false in production and the ADR needs amending regardless of which fix BUG-010 gets.

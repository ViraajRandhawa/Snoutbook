# Devlog 2026-07-27-001: No dead-end scans, recovering a lost session, and the Storage-rules root cause

> **Purpose:** Records development session 001 of 2026-07-27.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0020](../../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md) · [ADR-0019](../../02-architecture/decisions/ADR-0019-background-normalized-banding.md) · [TD-STORAGE-RULES](../tech-debt.md) · [F-011](../../05-planning/features/F-011-scan-and-identify.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-27 |
| **Session objective** | Remove "No match found" from the product — a scan that finds a dog should always end on a dog |
| **Time spent** | ~5h |
| **Overall project progress** | M0 done (`v0.0.1`); M1 code-complete; M2 machinery complete and measured; 1 of 6 milestones done |
| **Confidence level** | **High** on the scan change (unit-tested, deployed, live health verified) and on the Storage-rules root cause (IAM evidence, not a theory). **Not verified:** the low-band payload has not been exercised against the live service with a real photo — that needs a device scan |

## Tasks completed

- **[ADR-0020](../../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md)** — `build_match()` returns candidates on *every* band; the app renders a `low` result as "Closest we know" + `N% similar` + a hedge + register CTA. "No match found" no longer exists in the product.
- **Recovered an entire lost session** (2026-07-26) that existed only inside a deployed container image, then integrated it.
- **TD-STORAGE-RULES root-caused and downgraded S1 → S3** — hardened rules deployed and verified against the live ruleset.
- **`app/test/ai_client_test.dart`** — the band → outcome mapping had no test at all; now 6.
- Deployed `ai-service:adr0020-438d995` → revision `pawid-ai-dev-00010-2fb`, and the hardened `storage.rules`.

## Features progressed

- **F-011 Scan & Identify**: T1 extended (`ScanOutcome.weak`, candidate fall-through, tests); T6 now partial — the LOW/weak and empty-gallery states are built; AC7 added.
- **F-010 / F-008**: unchanged by this session's own work, but the recovered 2026-07-26 session's changes to both are now in `main` rather than only in a container.

## Architecture changes

- [ADR-0020](../../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md) added — amends ADR-0010's *payload*, not its policy shape.
- [API Spec](../../02-architecture/api-spec.md) — `low` band ⇒ empty candidates is **retired**; empty now means genuinely none.
- [Confidence & Matching](../../03-ai/confidence-and-matching.md) — new "what a band decides, and what it does not" section covering both regimes.
- [Data Model](../../02-architecture/data-model.md) — `scans.outcome` gains `weak_shown`; `no_match` narrows to the empty gallery.
- [Screens S-06](../../01-product/screens.md) / [Flow C](../../01-product/user-flows.md) — five result states, not four.
- `storage.rules` — rewritten: `create` gains content-type + size checks, `update`/`delete` denied outright.

## Files modified

- `ai-service/app/pipeline/ranking.py` (`build_match`), `real.py` (stale comment)
- `ai-service/tests/test_ranking.py`
- `app/lib/data/ai_client/ai_client.dart`, `data/scan/scan_result.dart`, `features/scan/presentation/scan_screen.dart`
- `app/test/ai_client_test.dart` (new)
- `storage.rules`
- `docs/` — ADR-0020 (new), api-spec, confidence-and-matching, identification-pipeline, data-model, screens, user-flows, F-011, decision-log, tech-debt, ADR index, INDEX

## Problems encountered → solutions

- **Problem:** the deploy failed — `ValueError: Unknown embedder model id 'dinov2-s-v2'`. → **Solution:** the live service was running code that was **in no commit and no branch**. Built locally with `docker build` and pushed straight to Artifact Registry, so there was no Cloud Build source archive either. Recovered `app/` and `scripts/` by pulling the image manifest from Artifact Registry and extracting the two small source layers directly — no Docker daemon needed (Docker Desktop wasn't running). Owner then found the original tree on the Mac and pushed it as `1f38e19`, which was strictly better: the container never held `docs/` or `tests/`.
- **Problem:** two different **ADR-0019**s had been written a day apart on two machines. → **Solution:** the older one (background-normalized banding) kept 0019 since it was already referenced from deployed code; this session's renumbered to **ADR-0020**, with all twelve references chased down.
- **Problem:** rebasing produced seven conflicts, and the ones git *auto*-merged were the dangerous ones. → **Solution:** resolved so measured work always beat assumptions — the 2026-07-26 thresholds (`0.70/0.55/0.12`) kept, this session's stale `0.80/0.60/0.05` table discarded. The real catch was in `ai_client.dart`: `nearby` was read from `top['nearby']`, a variable the new candidate-walk loop had deleted, so `nearby` now reads from *whichever* candidate is actually rendered.
- **Problem:** `identification-pipeline.md` stage 5 still described banding as "score + margin", never mentioning separation. → **Solution:** fixed; the 2026-07-26 session had missed this one file.
- **Problem:** TD-STORAGE-RULES — three prior rounds of live debugging had failed to explain why `firestore.get()` 403'd with correct ownership values. → **Solution:** followed the tech-debt entry's own recorded lead into Firebase's docs, which note that cross-service Rules need a one-time permission grant. `gcloud projects get-iam-policy` then showed the Firebase Rules service agent holds **only** `roles/firebaserules.system` — no Firestore read. The rule was never wrong; the grant was missing. The 2026-07-25 region-mismatch theory is not supported by the docs.

## Architectural decisions

- **ADR-0020** — A scan always surfaces the closest dog; `low` hedges instead of dead-ending (Accepted). Amends ADR-0010's payload; ADR-0019's band selection is untouched.
- One decision-log row for the above.

## Lessons learned

- **The measurement that most justified this feature was the one that looked like an argument against it.** The 2026-07-26 impostor run found that a scan of a dog *not registered at all* still produces a top score with a median of 0.611 and a max of 0.800. That is precisely why the `low` card says **"N% similar"** and never "N% match", and why the hedge is load-bearing rather than decorative. Showing a number with an honest label beats silence, which implies a certainty the service does not have.
- **A green test suite and a successful deploy both lied this session.** `gcloud run deploy` exiting zero was the first hint anything was wrong only because it *didn't* — the crash came from a startup path no test covers. And every gate was green against a repo that did not match production. Verification has to end at the running system: this session's habit of reading `/v1/healthz` and re-fetching the deployed ruleset caught what the tooling's own success messages would not have.
- **"Deployed" is not "committed".** Two `-dirty` image tags in the build history were the visible symptom of a workflow that had been shipping uncommitted trees for days. The drift was invisible from the repo — `git log`, branches, and grep all showed nothing — which is exactly what made it dangerous.
- **The unfixable-looking bug had a documented answer.** TD-STORAGE-RULES survived three debugging rounds and a severity-1 label because every round attacked the *rule*. The tech-debt entry's own "check the docs" lead, followed once, produced the answer in two fetches. Writing down the leads was what made that possible.

## Technical debt

- **Created:** none.
- **Reduced:** **[TD-STORAGE-RULES](../tech-debt.md) S1 → S3.** Overwrite and delete are denied, so defacement and data loss are gone; the residual gap is inert orphan uploads, bounded by an `image/*` check and a 5 MB cap. Full registrant-only is now one IAM grant plus one deploy, both recorded in `storage.rules` itself.
- **Unchanged:** [TD-003](../tech-debt.md) (thresholds measured on one dog, not `field-v1`).

## Current blockers

- **`field-v1` still does not exist.** Unchanged, and now the only thing standing between the project and real calibration.
- **The `low`-band payload is deployed but not field-confirmed.** Unit tests cover `build_match`; no real photo has gone through the live service to see a `weak` card. First device scan of an unregistered dog is the check.
- **Storage rules still have no automated test suite.** The emulator needs a JDK, which the Windows box lacks (the Mac has one — `tools/rules_suite.js` runs 79/79 there). Today's rules were verified by re-fetching the deployed ruleset, not by tests.

## Next recommended actions

1. **Scan an unregistered dog on a device** — confirm the "Closest we know · N% similar" card renders and reads as a shrug, not an identification. This is the one thing this session could not verify itself.
2. **Grant the Firestore-viewer role to the Firebase Rules service agent**, add the `firestore.get()` clause back to `storage.rules`, and verify a real registrant upload on-device. That closes TD-STORAGE-RULES for good.
3. **Go and register real street dogs.** Every blocker that used to stand in front of `field-v1` is now down.

## Open questions raised

- **Should the "Usually seen around here" chip show on a `weak` card at all?** Location is a real, independent fact about the candidate, so it is currently shown at every band. But a positive green chip does soften a card whose entire job is to look uncertain. Cheap to suppress on `weak` if the field test says it reads as reassurance.
- **How often will a `low` card show a dog the user can see is wrong?** Given the 0.611 median against a 100-dog gallery, probably often. That may be fine — an obviously-wrong dog is self-correcting, whereas a plausible-but-wrong one is the dangerous case — but it is an assumption about how people read the card, and it has not been tested on anyone.

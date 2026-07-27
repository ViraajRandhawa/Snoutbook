# Devlog 2026-07-26-001: Embedder geometry fix, measured thresholds, geotagging

> **Purpose:** Records development session 001 of 2026-07-26.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [BUG-008](../bugs.md) · [ADR-0019](../../02-architecture/decisions/ADR-0019-background-normalized-banding.md) · [ADR-0008](../../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md) · [F-010](../../05-planning/features/F-010-embedding-and-search.md) · [F-011](../../05-planning/features/F-011-scan-and-identify.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-26 |
| **Session objective** | Make scanning actually recognise a dog from a *different* photo than the one it was registered with, and add coarse geotagging as a ranking signal |
| **Time spent** | ~4h |
| **Overall project progress** | M0 done (`v0.0.1`); M1 code-complete; M2 machinery complete and now **measured** for the first time; 1 of 6 milestones done |
| **Confidence level** | **High** in the diagnosis and the fix — both were measured on the real registered dog's photos through the real pipeline, not reasoned about. **Low** in the absolute accuracy numbers, unchanged: one dog is not an evaluation set |

## Tasks completed

- **BUG-008 root-caused and fixed** — the reported symptom ("matches the same photo, fails on a new one") turned out to be two independent causes, one geometric and one a threshold.
- **F010-T1 revisited** — new embedder `dinov2-s-v2` (square crop, letterbox, `concat(CLS, patch-mean)`, flip-averaged).
- **ADR-0019** — background-normalized confidence banding.
- **F011-T? (geo)** — coarse location captured at registration and sent with each scan; real geohash distance replaces the prefix proxy; `w_geo` live at 0.06.
- **New bake-off harness** — `scripts/embedder_bakeoff.py`, the evaluation Q-003/Q-004 have been blocked on.
- Deployed: image `ai-service:dinov2-s-v2-1` → revision `pawid-ai-dev-00008-2cg`, Firestore rules, and a full re-embed of every stored photo.

## Features progressed

- **F-010 Embedding & Search**: embedder replaced and, for the first time, *measured*; evaluation harness now exists.
- **F-011 Scan & Identify**: the scan now returns confident matches for new photos of a registered dog; geo signal wired end to end; `nearby` surfaced in the result card.
- **F-008 Detection**: gate now emits a square crop (blur still judged on the tight box).

## Architecture changes

- [ADR-0019](../../02-architecture/decisions/ADR-0019-background-normalized-banding.md) added (extends, does not supersede, ADR-0010).
- [Confidence & Matching](../../03-ai/confidence-and-matching.md) — band policy rewritten as two regimes; calibration procedure gains the separation statistic.
- [Embedding & Search](../../03-ai/embedding-and-search.md) — preprocessing contract now mandates squaring before resize.
- [API Spec](../../02-architecture/api-spec.md) — additive `candidates[].nearby`; `pipelineVersion` `2026-07-b`.
- [Data Model](../../02-architecture/data-model.md) — `approxLocation` is real, with the geohash-5 length enforced in rules.

## Files modified

- `ai-service/app/pipeline/` — `embedding.py` (rewritten), `gate.py` (`_squared_crop`), `ranking.py` (separation + geo), `geo.py` (new), `registry.py`, `real.py`
- `ai-service/app/` — `config.py` (calibrated thresholds + new knobs), `api/schemas.py` (`nearby`)
- `ai-service/scripts/` — `embedder_bakeoff.py` (new), `backfill_embeddings.py` (import path fix)
- `ai-service/tests/` — `test_geo.py` (new), `test_ranking.py`, `test_gate.py`
- `app/lib/core/location/` — `geohash.dart`, `location_service.dart` (new)
- `app/lib/` — `data/dogs/{dog,dog_repository}.dart`, `data/ai_client/ai_client.dart`, `data/scan/scan_result.dart`, `features/{scan,register}/…`
- `firestore.rules`, `tools/rules_suite.js`, `app/ios/Runner/Info.plist`, `app/android/app/src/main/AndroidManifest.xml`, `ai-service/Dockerfile`

## Problems encountered → solutions

- **Problem:** "AI works on the same photo, fails on a new one" — a symptom with many plausible causes (thresholds, model quality, capture pipeline). → **Solution:** refused to guess. Pulled the one registered dog's three real photos out of the live Storage bucket, built a local Python 3.12 + torch environment (none existed on this machine), and pushed them through the actual detector → gate → embedder. The numbers answered it immediately: same-dog pairs scored **0.62–0.71** against a `band_high` of **0.80**. No genuine match could ever have passed.
- **Problem:** that only explained the threshold half. Why were same-dog scores as low as 0.62 for one clearly recognisable beagle? → **Solution:** read what the preprocessing actually did. timm's canonical eval transform is `Resize(short side) → CenterCrop`. A dog box is rarely square, so the centre-crop *discarded whichever end of the dog the box was long in* — torso on a lying dog, chest on a standing one. Which part of the dog got embedded depended on the dog's pose. An identical image still matched itself perfectly, which is exactly why the bug presented the way it did.
- **Problem:** MegaDescriptor-T — the one model in the registry actually trained for animal individual re-ID — was the obvious accuracy lever. → **Solution:** checked the licence before the code. CC-BY-NC-4.0, which the project's own dependency rules already ban for anything shipped. Closed the gate permanently rather than leaving it open to be re-argued, and took the general-purpose backbone route.
- **Problem:** no way to know whether new thresholds were safe, since the only positive data is one dog. → **Solution:** built a 100-dog impostor gallery (60 beagle-family hard negatives from Stanford Dogs) and measured the *wrong*-answer distribution directly, by scanning each photo against a gallery with its own dog removed. This produced the session's most uncomfortable and most valuable number — see Lessons.
- **Problem:** the emulator-backed rules suite couldn't run (no Java); `brew install --cask temurin` needs sudo, unavailable non-interactively. → **Solution:** `brew install openjdk` (formula, no sudo) and prepend `/opt/homebrew/opt/openjdk/bin` to `PATH`. Suite runs: 79/79.
- **Problem:** the backfill script needs Firebase credentials, and no application-default credentials exist on this machine. → **Solution:** a scratchpad-only shim passing the already-authenticated `gcloud` user session into `firebase_admin`, instead of minting a long-lived service-account key. The documented path remains `gcloud auth application-default login`.
- **Problem:** `python scripts/backfill_embeddings.py`, exactly as its own usage line and the deployment docs say to run it, failed with `ModuleNotFoundError: No module named 'app'`. → **Solution:** the script only ever put `scripts/` on the path. Added the service root, as the bake-off harness does.

## Architectural decisions

- **ADR-0019** — Confidence bands read the top score against the field, not a fixed number (Accepted). Extends ADR-0010.
- Five decision-log rows: embedder swap, MegaDescriptor licence closure, threshold recalibration, `w_geo` → 0.06, location capture shipping.

## Lessons learned

- **The most important number this session was the one that made the fix look worse.** Scanning a dog whose correct match is *absent* from the gallery still produced a top score with a median of 0.611 and a maximum of 0.800 — overlapping the true-match range almost entirely. No threshold combination reached the project's ≤ 2% false-high goal while catching more than a third of true matches. The honest conclusion is that **[R-004](../risks.md) separability is not resolved**, and the shipped thresholds are safe today only because the gallery has one dog in it. This is recorded in ADR-0019 and in [Confidence & Matching](../../03-ai/confidence-and-matching.md#band-policy) rather than being quietly rounded off, because the next person to raise `band_high` needs to know what it costs.
- **A threshold is a statement about a distribution, and nobody had ever looked at the distribution.** `0.80` survived from 2026-07-13 to today, through an entire pipeline build and two field-test sessions, correctly labelled a placeholder the whole time. Labelling it did not protect anyone. This is the same failure shape as [BUG-004](../bugs.md)'s blur constant, three sessions earlier — a number calibrated against nothing, guarded by a green test suite that only ever fed it synthetic input. **Both times the fix started with "get a real photo and measure."** That should now be the first move on any accuracy complaint, not the last.
- **Preprocessing is model behaviour.** The bug was not in a model, a threshold, or the search index; it was in a resize. The docs already said "preprocessing is part of the model identity" — the code just quietly used a library default that contradicted the intent.
- **Ops scripts need to be run, not just written.** The backfill's import bug meant the documented recovery path had never once been executed. It was the safety net for exactly this kind of migration.

## Technical debt

- **Created:** none new. The `spot-v0` evaluation set is a stopgap, explicitly recorded as such in the [Model Registry](../../03-ai/model-registry.md#evaluation-sets) rather than as debt.
- **Resolved:** none fully. [TD-003](../tech-debt.md) (uncalibrated thresholds) is *reduced, not repaid* — the numbers are now measured rather than invented, but on one dog.
- **Unchanged and still open:** [TD-STORAGE-RULES](../tech-debt.md) (S1) — untouched this session.

## Current blockers

- **[TD-STORAGE-RULES](../tech-debt.md) (S1)** — still the top blocker, unchanged: Storage rules are auth-only, so any signed-in user can overwrite any dog's photos. Fix before registering dogs at scale.
- **`field-v1` still does not exist.** Everything this session did makes collecting it *possible* (scanning now works); nothing replaces it.
- **One unverified detail:** the backfilled embeddings were computed with local torch 2.13, while the deployed container runs torch 2.5.1. Cross-version ViT numerics should differ by float noise (well under any threshold's headroom), but this was not measured. The first live scan's logged `topScore` is the check — a self-match well below ~0.7 would point here, and re-running the backfill inside the container is the fix.

## Next recommended actions

1. **Scan the registered dog on a real device with a fresh photo** — the one verification this session could not perform itself (it needs a Firebase ID token from a signed-in app). Expect `band: high`; the service logs `topScore`, `separation`, and `geo` for every request.
2. **Fix TD-STORAGE-RULES**, then go and register real street dogs — the loop that was broken is now the loop that builds `field-v1`.
3. **Run `scripts/embedder_bakeoff.py --gallery field-v1`** once ~20 dogs exist, and recalibrate from numbers that can carry the weight. That run answers Q-003/Q-004 and either confirms or overturns every threshold set today.

## Open questions raised

- **Does the geo signal actually earn its 0.06?** It is switched on from first principles (ADR-0008's reasoning that territorial animals are geographically separable), not from evidence — no scan has yet had both a scanner location and a located dog. The bake-off's weight-at-a-time evaluation is where it gets tested; until then it is a plausible bonus, not a proven one.

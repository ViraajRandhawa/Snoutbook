# Devlog 2026-07-28-001: The breed feature, and four bugs found by measuring

> **Purpose:** Records development session 001 of 2026-07-28.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-009](../../05-planning/features/F-009-breed-classification.md) · [F-012](../../05-planning/features/F-012-breed-knowledge.md) · [BUG-009…012](../bugs.md) · [Model Registry](../../03-ai/model-registry.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-28 |
| **Session objective** | Clear the bug list, then make breed a real feature: estimated at registration, editable, used in ranking, and turned into interaction advice on the info card |
| **Time spent** | ~6h |
| **Overall project progress** | M0 done (`v0.0.1`); M1 code-complete; M2 machinery complete; F-009 now shipped end to end; F-012 started early. 1 of 6 milestones done |
| **Confidence level** | **High** on the code (app 108 tests, ai-service 91, all gates green, and the breed pipeline live-checked against real photographs). **Nothing is device-verified** — BUG-009/010/011 are filed "Fixed, awaiting device verification", and `firestore.rules` must be deployed *before* the new app build runs, or registration will break |

## Tasks completed

- **Four bugs found and three fixed.** The registry had **zero open bugs** at session start and every gate was green — so the bugs below were found by looking, and two of them by measuring rather than reading.
- **`POST /v1/breed`** — N photos of one dog, averaged raw distributions, one aggregated estimate.
- **Registration wizard breed field** — pre-filled from the estimate, editable, optional, persisted as registrant-owned `breedLabel`.
- **`w_breed` 0 → 0.04** — the soft-signal budget is now fully spent, at the ADR-0008 bound.
- **Breed knowledge content + the profile knowledge block** — 11 curated entries, DOs and DON'Ts, researched from reputable sources with their URLs shown in the app.
- **Live-checked the whole breed path against real dog photographs** on the local ML stack.

## Features progressed

- **F-009 Breed Classification**: T6–T9 added and done. **AC1 met on real data for the first time** — a real Indian Pariah dog returned `indie` top on both photos independently *and* on the aggregate. AC2 met only in the letter (see below).
- **F-012 Breed Knowledge**: pulled forward from M4. T1, T4, T5, T6, T7 done; T2 at 11 of ~30 entries; T3 (Firestore seed) still open.
- **F-011 Scan & Identify**: the result card now carries a breed line, and BUG-011 tightened its honesty.

## Architecture changes

- [API Spec](../../02-architecture/api-spec.md) — new `POST /v1/breed` section.
- [Data Model](../../02-architecture/data-model.md) — `dogs.breedLabel` added (registrant-owned, distinct from AI-owned `breedEstimate`); `photoBase64` redefined as a bounded thumbnail.
- [Confidence & Matching](../../03-ai/confidence-and-matching.md) — `w_breed` activated; stored-side preference for a human-confirmed label.
- [Model Registry](../../03-ai/model-registry.md) — new `web-dogs-v0` set and the first real detector comparison.
- `firestore.rules` — `breedLabel` added to `validDogShape` and both allowlists. **Must be deployed before the new app build ships.**
- No new ADR. Everything here lands inside ADR-0008's bound, ADR-0010's division of responsibility, and ADR-0011's curation rule; the one request that pushed against an ADR is discussed below.

## Files modified

- `ai-service/app/`: `api/breed.py` (new), `api/schemas.py`, `main.py`, `deps.py`, `config.py`, `pipeline/base.py`, `pipeline/real.py`, `pipeline/stub.py`, `admin/firebase.py`
- `ai-service/tests/`: `test_breed_contract.py` (new), `test_breed_aggregation.py` (new), `test_ranking.py`
- `app/lib/`: `data/breeds/breed_labels.dart` + `breed_knowledge.dart` (new), `core/widgets/breed_field.dart` (new), `features/dog_profile/presentation/breed_knowledge_block.dart` (new), `data/ai_client/ai_client.dart`, `data/dogs/dog.dart`, `data/dogs/dog_repository.dart`, `core/images/image_pipeline.dart`, `features/register/**`, `features/dog_profile/presentation/dog_profile_screen.dart`, `features/scan/presentation/scan_screen.dart`
- `app/assets/breeds/breed_knowledge.json` (new), `app/pubspec.yaml`
- `app/test/`: `breed_knowledge_test.dart`, `breed_knowledge_block_test.dart`, `breed_suggestion_test.dart` (all new), `ai_client_test.dart`, `core/images/image_pipeline_test.dart`, `register_wizard_test.dart`
- `firestore.rules`
- `docs/` — bugs, tech-debt, decision-log, model-registry, api-spec, data-model, confidence-and-matching, F-009, F-012, dashboard, this entry

## Problems encountered → solutions

- **Problem:** the bug list to "go through and fix" was empty — 8 bugs, all `Resolved`, all gates green. → **Solution:** said so plainly rather than inventing work, then went looking properly. Four real defects turned up, two of which (BUG-009, BUG-012) were invisible to reading and only appeared when something was *measured*. That is now three sessions running where measurement beat reasoning.
- **Problem:** was the inline hero image actually a problem, or did it just look like one? → **Solution:** measured instead of arguing. Four detail levels through the app's real `normalizeImage`: 593k characters for smooth content, 856k for moderate, **1.50M for detailed** — past both the rules cap and Firestore's document limit. The "moderate" number is the frightening one: it passes, at 95% of the cap.
- **Problem:** a fixed thumbnail quality was not enough — the harshest synthetic fixture still produced a 263k-character thumbnail against a 200k budget. → **Solution:** a quality ladder (75/60/45) with a hard byte budget, returning null rather than emitting an oversized hero. JPEG cost depends on content, so "usually small" had to be made "bounded".
- **Problem:** my first aggregation test asserted something arithmetically impossible — that a mean of sub-threshold indie masses would clear the threshold. → **Solution:** the test was wrong, not the code. Replaced with the case that genuinely distinguishes averaging from voting: three photos each *confidently* naming a **different** purebred. Per photo nothing looks indie; averaged, the distribution is flat and the heuristic correctly says indie/mix. That is the Indie problem in miniature.
- **Problem:** the knowledge block rendered a registrant's "Siberian Husky" under the heading "Mixed or unknown", because no husky entry exists and the fallback's *name* was being used. → **Solution:** caught by a widget test that failed for the right reason. The heading now always names the breed the dog was given; only the *content* falls back, and the block says out loud that it is generic.
- **Problem:** the wizard's state-machine tests started failing the moment the controller gained an AI dependency. → **Solution:** overrode `aiClientProvider` with a client pointed at no base URL — which is not a mock so much as the real "unconfigured build" path, and asserting the machine works identically through it is the point.

## Architectural decisions

Six decision-log rows, no new ADR. The one worth restating here:

**The DOs and DON'Ts are researched from the web at *authoring* time, not fetched at view time.** The request was to "pull some information from the web"; [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) (Accepted) rules out live retrieval and generation for this exact content. Rather than treat that as a blocker, the outcome the request wanted was delivered the way the ADR permits: reputable sources were searched and read (WHO on rabies first aid, ASPCA on canine body language, India's Animal Birth Control Rules 2023, peer-reviewed brachycephalic heat-risk work, Wikipedia on the Pariah landrace), the facts were written down and reviewed against the editorial rules, and **every entry carries its source URLs into the UI** where the reader can check them. The information comes from the web; the sentence a person reads while deciding whether to approach a strange dog was reviewed by a human first. It also works with no network, which matters for the actual use case.

## Lessons learned

- **An empty bug list is a statement about the tracker, not about the code.** Eight resolved bugs and 135 green tests coexisted with a defect that fails registration for exactly the dogs this app is for. The bugs that get filed are the ones someone tripped over; nobody had yet registered a dog standing on gravel.
- **The best test this session failed for the right reason.** The husky-under-"Mixed or unknown" bug was in code that had already been reviewed and shipped in the same hour. It surfaced because a widget test asserted what a *person would see*, not what the function returned.
- **Measuring is now three-for-three against reasoning.** BUG-004 (blur constant, ~60× wrong), BUG-008 (both band thresholds, unreachable), and today BUG-009 (hero size) and BUG-012 (detector recall) were all invisible to code review and obvious within minutes of running a number. The corollary bit today too: BUG-012's *first* plausible explanation was "the gate threshold is too strict", and reading the detector's raw scores — 0.024, 0.059 — killed that theory immediately. Guessing would have produced a fix that made the gate useless.
- **Knowing why not to fix something is worth as much as the fix.** Faster R-CNN is better on every photo for 92 ms and it still was not adopted, because a detector swap changes crops, which changes every embedding — the same mechanism as BUG-007/BUG-008. A one-line "improvement" would have silently ended all matching for every registered dog.

## Technical debt

- **Created:** [TD-BREED-WEIGHT](../tech-debt.md) (S3) — `w_breed = 0.04` is reasoned, not measured; bounded by a test and retired by the M3 calibration. [TD-BREED-CONTENT-SEED](../tech-debt.md) (S3) — breed content ships as a bundled asset only; changing it needs an app release until F012-T3 exists.
- **Unchanged:** [TD-003](../tech-debt.md), [TD-001](../tech-debt.md) (no CI), [TD-STORAGE-RULES](../tech-debt.md).

## Current blockers

- **`firestore.rules` must be deployed before the new app build is installed.** The build writes `breedLabel`, and the deployed ruleset's `hasOnly` allowlist will reject the whole registration until the new rules are live. This is the one ordering hazard in this session's work: `firebase deploy --only firestore:rules` first, app second.
- **The AI service must be rebuilt and redeployed** for `/v1/breed` and `w_breed` to exist in the field. Until then `suggestBreed` gets a 404 and degrades to an empty optional field — which is by design, but it means the registration breed suggestion simply will not appear.
- **Nothing here is device-verified.** BUG-009/010/011 and the whole breed UI need a real run on the Mac before any row becomes `Resolved`.
- **`field-v1` still does not exist** — unchanged, and now blocking three things instead of two (embedder bake-off, `w_breed`, and F-009's AC3).

## Next recommended actions

1. **Deploy rules, then the service, then the app — in that order** — and register a dog on-device. That single run verifies BUG-009 (a detailed photo registers), the breed suggestion appearing and being editable, and BUG-010 (gallery swiping).
2. **Scan a registered dog** and confirm the breed line and the knowledge block read as intended, including that the DOs/DON'Ts land before the fun facts on a real screen.
3. **Go and register real street dogs.** `field-v1` now gates the embedder bake-off, `w_breed`'s validation, and F-009's Indie-recall AC.

## Open questions raised

- **Should a `weak`-band scan show the knowledge block at all?** It currently does, since the block is rendered by the profile rather than the scan card. Reading how to greet an Indie is useful even when the *identity* is a shrug — but it does put confident-sounding content next to a deliberately unconfident match, which is the same tension ADR-0020 flagged for the "usually seen around here" chip.
- **Should the breed field be pre-filled at all, or offered?** Filed as **[Q-008](../open-questions.md)** — it turned out to be more than a UX preference: `breedLabel` is carried into the soft re-rank at confidence 1.0, so an unexamined pre-fill is a machine guess wearing a human's certainty.
- **Is 11 entries plus a fallback better than 30 thin ones?** The fallback content is genuinely useful — it is how to read *any* unfamiliar dog — so the marginal value of a thin husky entry may be lower than it looks.

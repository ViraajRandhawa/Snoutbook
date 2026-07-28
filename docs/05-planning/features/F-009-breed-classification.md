# F-009: Breed Classification

> **Purpose:** Specifies the breed-estimate stage — classifier integration, the Indie-aware label mapping, and estimate persistence.
> **Class:** Living · **Status:** In progress — classifier + Indie mapping/heuristic + first-photo write implemented & verified (2026-07-17); **registration-time estimate + editable breed field + soft-signal activation shipped 2026-07-28** (T6–T9, live-checked against real dog photographs); `field-v1` Indie-recall evaluation (T4, closes Q-004) pending owner photos
> **Milestone:** [M2](../milestones/M2-ai-core.md) · **Priority:** P2 · **Complexity:** M · **Type:** technical
> **Up:** [Feature Index](README.md) · **Related:** [Breed Classification](../../03-ai/breed-classification.md) · [Model Registry](../../03-ai/model-registry.md) · [Q-004](../../07-tracking/open-questions.md)

## Purpose

Give every dog an honest "looks like" — display value on profiles, soft signal for ranking ([ADR-0008](../../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md)) — while solving [the Indie problem](../../03-ai/breed-classification.md#the-indie-problem): classifiers that have never seen a Pariah dog must not be allowed to mislabel the majority of our subjects. P2 deliberately: identity (F-010) outranks description; a weak breed stage degrades gracefully ([pipeline failure table](../../03-ai/identification-pipeline.md#failure--edge-behavior-normative)).

## User story

As a user viewing any dog, I want a humble, plausible breed estimate — "Looks mostly Indie" — that is never confidently wrong about the street dogs around me.

## Scope

**In:** classifier integration (candidates `breed-stanford-v1` / `breed-imagenet-dogclasses-v1`), raw-label → display-space mapping table, Indie heuristic (config-tunable), `breed` block in `/analyze`, first-photo `breedEstimate` write on the dog doc, the registration-time `POST /v1/breed` estimate and its editable field, breed as a bounded soft ranking signal, evaluation vs. [Q-004](../../07-tracking/open-questions.md) closure.

**Two breed fields, on purpose.** `breedEstimate` is what the model saw and only the AI service may write it; `breedLabel` is what the person standing in front of the dog says, and only the registrant may write it. They answer different questions and neither is derivable from the other, so collapsing them would lose information — specifically, it would make it impossible to tell "the model guessed Indie" from "a human confirmed Indie", which is exactly the distinction the display voice and the soft signal both turn on.
**Out:** breed *content* display ([F-012](F-012-breed-knowledge.md)), soft-signal weight activation (M3 calibration), any fine-tuning ([AI Roadmap](../../03-ai/ai-roadmap.md)).

## Dependencies

- Requires: [F-008](F-008-dog-detection.md) (crops)
- Required by: [F-012](F-012-breed-knowledge.md) (labels to join content on); [F-011](F-011-scan-and-identify.md) display

## Tasks

- [x] **F009-T1** — Classifier module: `TimmImagenetBreed` loadable by `ACTIVE_BREED`; crop → raw dog-class probability vector (softmax restricted to dog classes) (`app/pipeline/breed.py`) *(M)*
- [x] **F009-T2** — Mapping layer: `app/pipeline/breed_labels.py` (`MAPPING_VERSION=breedmap-2026-07-a`) — 121 ImageNet dog synsets → ~30 display slugs + `indie`/`mixed`; Indie heuristic (trigger mass / flat top-1 / non-dominant group-spread), constants in config → top-3 + `indieOrMix` *(M)*
- [x] **F009-T3** — Wiring: `breed` block in `/analyze`; first-indexed-photo `breedEstimate` write on the dog doc; breed-stage failure → omit block, scan still succeeds (`app/pipeline/real.py`) *(S)*
- [ ] **F009-T4** — Evaluation on `field-v1` labels: display-space top-1, **Indie recall**, confusion table → [Model Registry](../../03-ai/model-registry.md); pick model, close Q-004. **Blocked on owner `field-v1` photos** *(M)*
- [x] **F009-T5** — Tests: mapping-layer units (each heuristic rule + boundary constants + no-raw-leak + table completeness) in `tests/test_breed_mapping.py` *(S)*
- [x] **F009-T6** — `POST /v1/breed` (2026-07-28): N photos of one dog → detect/gate/crop/classify each → **average the raw distributions** → display mapping + Indie heuristic on the aggregate. Rejected photos are skipped, not fatal; the gate's typed rejection propagates only when nothing survives. `app/api/breed.py`, `RealPipeline.breed_from_photos`, `BreedResponse` *(M)*
- [x] **F009-T7** — Registration wizard: breed suggestion requested on leaving the photos step (so the round-trip overlaps the nose step), rendered as an **editable, optional** field on the details step in the estimate voice, persisted as the registrant-owned `dogs/{dogId}.breedLabel`. Editable again from the profile's edit sheet. Every failure path degrades to an empty optional field — registration never depends on it *(M)*
- [x] **F009-T8** — Soft-signal activation: `w_breed` 0 → 0.04 within the ADR-0008 bound, and `get_dog_meta` prefers a registrant-confirmed `breedLabel` (confidence 1.0) over the AI's `breedEstimate`. **Unvalidated on field data** — see [TD-003](../../07-tracking/tech-debt.md) *(S)*
- [x] **F009-T9** — Tests: aggregation rules against controllable classifiers (`tests/test_breed_aggregation.py`), route contract + limits (`tests/test_breed_contract.py`), client + wizard behaviour (`app/test/breed_suggestion_test.dart`) *(M)*

## Acceptance criteria

- [x] AC1: A typical Indie crop yields `indie` in top position with `indieOrMix: true` (fixture-pinned for regression). **Met on real photographs, 2026-07-28** — both photos of one real Indian Pariah dog independently returned `indie` top (0.608 / 0.517, `indieOrMix: true`), and the two-photo aggregate returned `indie` 0.563. Pooling four different Indies gave `indie` 0.663.
- [~] AC2: A clear Labrador crop yields `labrador-retriever` top-3 with sane confidence. **Partially met, honestly recorded:** on a real Labrador portrait the top-3 was `sighthound` 0.511 / `indie` 0.489 / `labrador-retriever` 0.272 — the right label *is* in the top-3, so the letter of AC2 holds, but the classifier led with the wrong breed and the group-spread rule then flagged a purebred as indie/mix. A clear German Shepherd, by contrast, scored 0.996 with `indieOrMix: false`, and a Beagle 0.603. **This is the estimate being weak, not broken** — the output is a hedge rather than a confident wrong answer, which is the designed failure mode — but it is why breed is P2, why `w_breed` is the smaller soft weight, and why the field is editable. Real closure belongs to T4 on `field-v1`.
- [ ] AC3: Indie recall ≥ 0.8 and purebred top-3 ≥ 0.7 on `field-v1` — or the shortfall + retuned heuristic + honest numbers recorded.
- [ ] AC4: Classifier exception during a scan → response without `breed` block, scan succeeds, ERROR logged.
- [ ] AC5: Every label emitted exists in the display space (no raw model label can leak to clients).

## Definition of Done

Standard DoD + Q-004 closed with registry evidence + mapping table documented next to [Breed Classification](../../03-ai/breed-classification.md) reality.

## Risks & mitigations

Indie heuristic overfitting to `field-v1`'s ~20 dogs → constants stay config; M3+ scans provide the re-tuning corpus · users offended by wrong guesses on pets → estimate voice + top-3 display soften; wrongness is measured, not denied ([Known Limitations](../../07-tracking/known-limitations.md)).

## Expected outcome

Breed output that is *useful when right and harmless when wrong* — Indies named with respect, purebreds recognized plausibly, and no confident nonsense anywhere.

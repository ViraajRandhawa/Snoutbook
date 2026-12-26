# Testing Strategy

> **Purpose:** Defines what gets tested at which level in each component, how acceptance criteria become tests, and the manual/AI evaluation protocols.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Coding Standards](coding-standards.md) · [Feature template](../00-meta/templates/template-feature.md) · [Release Checklist](../06-operations/release-checklist.md)

Posture for V1: **test the seams and the safety-critical logic hard; don't chase coverage numbers.** The riskiest defects live at: the API contract, the band policy, security rules, and the image pipeline. Those get tests first. UI pixel-perfection does not.

## The pyramid, per component

### Flutter app (`app/test/`)

| Level | Scope | Tools |
|---|---|---|
| Unit | domain models, mappers, controllers/notifiers with faked repositories | `flutter_test`, Riverpod overrides |
| Widget | each screen's loading/empty/error/success states ([Screens](../01-product/screens.md) mandates the states; tests enforce them) | `flutter_test` + fake providers ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md) makes this cheap) |
| Integration (thin) | auth gate redirect logic; registration wizard draft state machine; scan flow state machine against a stubbed AI client | `integration_test` on emulator, added at M3 |

Repositories against real Firebase are covered by emulator-backed tests (below), not mocked-SDK unit tests — mocking Firestore teaches nothing.

### The main paths on an iPhone simulator (`app/integration_test/main_paths_test.dart`)

What breaks *between* screens: sign up through the mail's link, stay signed in, scan and pick, scan and add, comment, archive, restore, delete, no signal, killed halfway through adding, an older saved login, delete the account. Runs on GitHub (`.github/workflows/ios-sim.yml`, free on a public repository) and keeps a picture of every step for 14 days.

- **Real:** the app as built, a local Supabase with this branch's migrations and rules, this branch's ai-service. **Stand-ins:** the camera (`SimCamera`) and the AI's three models (`ai_server.py`: a photo's average colour decides which dog it is, and every dog is a Labrador); the service around them is the shipped code, so its answers have their real shape. Never the live project; its hosts are blocked on the runner.
- **One launch of the app per scenario** (`.github/scripts/ios-sim/run.py`), so a kill is a real kill. An error nobody caught fails the launch. There are no retries: a test that fails now and then has a cause.
- **To read a failure:** `gh run download <run> -n ios-simulator-pictures`, then `summary.md`, the `failed` picture, and the `step:` lines in `phone.log`.
- **Not covered:** Sign in with Apple or Google, the system photo picker, push, the real models, the claim of old Firebase accounts, a real older build, a real phone.

### AI service (`ai-service/tests/`)

| Level | Scope | Tools |
|---|---|---|
| Unit | quality-gate math, label mapping (incl. **Indie heuristic cases**), soft-signal formula bounds, band policy edge cases (margin rule! empty index!), ID-map bookkeeping | `pytest`; pipeline models faked with tiny stubs |
| API | every endpoint × every [error-envelope case](../02-architecture/api-spec.md#error-envelope-all-non-2xx); auth dependency (missing/expired token); response schema = spec | `pytest` + FastAPI `TestClient`; Firebase Admin faked |
| Pipeline smoke | real models over 3–4 fixture images (dog / no-dog / blurry / two-dogs): asserts *plumbing*, not accuracy | `pytest -m slow`, run before deploys, not every commit |

**Band policy and gate thresholds are pure functions by construction** (config in, verdict out) — the safety-critical logic is trivially and exhaustively unit-tested.

### Firebase security rules

**Implemented (2026-07-17): `tools/rules_suite.js`** — run `npm run test:rules` in `tools/` (wraps `firebase emulators:exec --only firestore`). 75 hermetic checks assert the entire [access table](../02-architecture/security.md#authorization-firestore--storage-rules) — each row's allowed and (crucially) denied cases, including "client tries to write `embedding`/`breedEstimate`" ⇒ denied (at create *and* by tamper-on-update), and the wizard's atomic dog+photos batch (`getAfter`). Rules changes without accompanying suite changes don't merge. `tools/probe_chat_rules.js` remains as an occasional smoke test that the *deployed* rules match the repo.

## Acceptance criteria → tests

Feature ACs ([template](../00-meta/templates/template-feature.md)) are written to be testable; each AC maps to at least one automated test **or** a scripted manual check. The feature's Definition of Done requires the mapping to exist; the [Release Checklist](../06-operations/release-checklist.md) re-runs the P1 features' ACs end-to-end.

## AI evaluation

*(the protocol behind [Model Registry](../03-ai/model-registry.md) numbers and [Q-003](../07-tracking/open-questions.md)/[Q-004](../07-tracking/open-questions.md))*

Model *accuracy* is not unit-testable — it's measured, on `field-v1` (built in M2: ~20 dogs × 3–5 photos, ≥ 60% Indies, multi-day):

1. **Embedder:** leave-one-photo-out top-1 accuracy; same-dog vs. different-dog cosine histograms; hard-pair table (5 most similar dog pairs — the R-004 gate).
2. **Breed:** top-1 on display space; Indie recall ≥ 0.8 bar; confusion table kept.
3. **Gate:** no-dog rejection rate on non-dog photos ≥ 95%.

Manual for V1 by design; automation is the [AI Roadmap's](../03-ai/ai-roadmap.md#horizon-1--planned-next-post-v1-triggers-defined) first horizon. Numbers land in the registry with their set id — including for rejected models.

### Three harnesses, answering three different questions

They are not substitutes and the difference is worth keeping straight — using the wrong one is how a model gets declared fine on evidence that never tested it:

| Harness | Question | What it would miss |
|---|---|---|
| `ai-service/scripts/smoke_pipeline.py` | Does the stack run end to end? | Everything about accuracy — it scans the photo it just indexed, so a perfect self-match proves only that the wiring is connected |
| `ai-service/scripts/crossphoto_eval.py` | Can it name a dog from a photo it has never seen? | The app. It calls the pipeline in-process, so the image pipeline, Storage, the batch write, the index calls and the scan UI are all out of frame |
| `app/integration_test/live_register_scan_loop_test.dart` | Does the loop work **as a person would do it**? | Nothing in the app path — it drives the real wizard and the real scan screen against the deployed service. Slowest, and it writes real dogs to the dev project |

Set-building for the middle two: `ai-service/scripts/fetch_eval_dogs.py` assembles individually-identifiable dogs from Wikimedia Commons. It is a **stand-in, not a substitute for `field-v1`**: mostly Western pedigree dogs photographed by professionals, which is a different question from Indian street dogs photographed by a stranger on a phone.

## Manual field protocol (M3+, the "Meet Bruno" gate)

Two physical iPhones (the primary test platform — [ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)), real street conditions: register on A (full wizard incl. nose print), scan on B same-day and different-day; scan an *unregistered* lookalike; scan in poor light. Outcomes logged against the [M3 exit criteria](../05-planning/milestones/M3-scan-and-identify.md). Every release-checklist run repeats an abbreviated version.

## What we deliberately don't test in V1

Golden-image UI tests (churn > value at this stage), load testing (pilot scale), Firestore emulator for *app* unit tests (repositories are thin; rules tests cover the contract). Revisit as [tech debt](../07-tracking/tech-debt.md) when triggers hit (TD-005 tracks the integration-test gap until M3).

## When tests run

Locally: unit+API suites before every merge to `main` (`flutter analyze && flutter test` · `ruff check && pytest`); smoke suite + rules tests before any deploy. CI automation is TD-001 (target: M2) — until then the [session workflow](../00-meta/session-workflow.md) end protocol is the enforcement.

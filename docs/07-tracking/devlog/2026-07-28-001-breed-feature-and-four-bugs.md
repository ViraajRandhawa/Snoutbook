# Devlog 2026-07-28-001: The breed feature, a retracted bug, and a collision

> **Purpose:** Records development session 001 of 2026-07-28.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-009](../../05-planning/features/F-009-breed-classification.md) · [F-012](../../05-planning/features/F-012-breed-knowledge.md) · [BUG-025…027](../bugs.md) · [Model Registry](../../03-ai/model-registry.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-28 |
| **Session objective** | Clear the bug list, then make breed a real feature: estimated at registration, editable, used in ranking, and turned into interaction advice on the info card |
| **Landed as** | A merge, not a fast-forward. This session ran on Windows in parallel with session **2026-07-27-002**'s bug hunt on the Mac; the two collided on four bug IDs and on one finding, and the reconciliation is written up below |
| **Time spent** | ~6h |
| **Overall project progress** | M0 done (`v0.0.1`); M1 code-complete; M2 machinery complete; F-009 now shipped end to end; F-012 started early. 1 of 6 milestones done |
| **Confidence level** | **High** on the breed code (app 108 tests, ai-service 92, all gates green, live-checked against real photographs). **Lower on my own bug triage than when the session started** — one of the four bugs I filed was retracted on landing after the parallel session measured the real thing. **Nothing is device-verified**; BUG-025/026 are "Fixed, awaiting device verification", and `firestore.rules` must be deployed *before* the new app build runs, or registration breaks |

## Tasks completed

- **Three bugs filed and two fixed** ([BUG-025](../bugs.md), [BUG-026](../bugs.md), [BUG-027](../bugs.md)); **a fourth was filed and then retracted** — see below. The registry showed **zero open bugs** at session start and every gate was green, which turned out to be a fact about the tracker rather than the code: a parallel session was filing sixteen at the same moment.
- **Fixed [BUG-012](../bugs.md) from that other hunt** — the one my own change made worse.
- **`POST /v1/breed`** — N photos of one dog, averaged raw distributions, one aggregated estimate.
- **Registration wizard breed field** — pre-filled from the estimate, editable, optional, persisted as registrant-owned `breedLabel`.
- **`w_breed` 0 → 0.04** — the soft-signal budget is now fully spent, at the ADR-0008 bound.
- **Breed knowledge content + the profile knowledge block** — 11 curated entries, DOs and DON'Ts, researched from reputable sources with their URLs shown in the app.
- **Live-checked the whole breed path against real dog photographs** on the local ML stack.
- **Reconciled two parallel sessions** — a four-way bug-ID collision, one contradicted finding, and a dashboard whose priorities had to be re-ordered around two production S1s that did not exist when this session began.

## Features progressed

- **F-009 Breed Classification**: T6–T9 added and done. **AC1 met on real data for the first time** — a real Indian Pariah dog returned `indie` top on both photos independently *and* on the aggregate. AC2 met only in the letter (see below).
- **F-012 Breed Knowledge**: pulled forward from M4. T1, T4, T5, T6, T7 done; T2 at 11 of ~30 entries; T3 (Firestore seed) still open.
- **F-011 Scan & Identify**: the result card now carries a breed line, and [BUG-026](../bugs.md) tightened its honesty.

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

- **Problem:** the bug list to "go through and fix" was empty — 8 bugs, all `Resolved`, all gates green. → **Solution:** said so plainly rather than inventing work, then went looking properly. Three real defects turned up (plus one claim that did not survive contact with the parallel session's data). Unknown to this session, a hunt on the other machine was filing sixteen more at the same time.
- **Problem:** was the inline hero image actually a problem, or did it just look like one? → **Solution:** measured — and then measured the *wrong thing*, concluding it broke registrations when it does not. Fully written up under "The retraction" below; the short version is that a synthetic fixture at 1.50M characters is not evidence about photographs that measure 236k–492k.
- **Problem:** a fixed thumbnail quality was not enough — the harshest synthetic fixture still produced a 263k-character thumbnail against a 200k budget. → **Solution:** a quality ladder (75/60/45) with a hard byte budget, returning null rather than emitting an oversized hero. JPEG cost depends on content, so "usually small" had to be made "bounded".
- **Problem:** my first aggregation test asserted something arithmetically impossible — that a mean of sub-threshold indie masses would clear the threshold. → **Solution:** the test was wrong, not the code. Replaced with the case that genuinely distinguishes averaging from voting: three photos each *confidently* naming a **different** purebred. Per photo nothing looks indie; averaged, the distribution is flat and the heuristic correctly says indie/mix. That is the Indie problem in miniature.
- **Problem:** the knowledge block rendered a registrant's "Siberian Husky" under the heading "Mixed or unknown", because no husky entry exists and the fallback's *name* was being used. → **Solution:** caught by a widget test that failed for the right reason. The heading now always names the breed the dog was given; only the *content* falls back, and the block says out loud that it is generic.
- **Problem:** the wizard's state-machine tests started failing the moment the controller gained an AI dependency. → **Solution:** overrode `aiClientProvider` with a client pointed at no base URL — which is not a mock so much as the real "unconfigured build" path, and asserting the machine works identically through it is the point.

## Architectural decisions

Six decision-log rows, no new ADR. The one worth restating here:

**The DOs and DON'Ts are researched from the web at *authoring* time, not fetched at view time.** The request was to "pull some information from the web"; [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) (Accepted) rules out live retrieval and generation for this exact content. Rather than treat that as a blocker, the outcome the request wanted was delivered the way the ADR permits: reputable sources were searched and read (WHO on rabies first aid, ASPCA on canine body language, India's Animal Birth Control Rules 2023, peer-reviewed brachycephalic heat-risk work, Wikipedia on the Pariah landrace), the facts were written down and reviewed against the editorial rules, and **every entry carries its source URLs into the UI** where the reader can check them. The information comes from the web; the sentence a person reads while deciding whether to approach a strange dog was reviewed by a human first. It also works with no network, which matters for the actual use case.

## The retraction, and what it cost

The most useful thing this session produced may be the bug it got wrong.

I filed an S2 claiming the base64 hero image in the dog document could exceed
`firestore.rules`' 900,000-character cap and Firestore's 1 MiB limit, failing
the entire atomic registration for exactly the dogs this app is for — a street
dog on gravel or grass. The evidence was a measurement, which is this project's
standing rule, and the number was real: 1,504,180 characters.

It was a measurement of the wrong thing. The fixture was 4-pixel random colour
blocks with per-pixel grain, which no camera produces. Pushed through the same
code, nine real photographs measure **236,132–491,752 characters**, and session
002's independent hunt — which reached the hero from the other direction, as a
list-payload cost — measured the heroes actually stored in the live project at
**80–92 KB**. Both sessions measured; only one measured the real thing.

The thumbnail change survives on its merits and is folded into that session's
[BUG-015](../bugs.md) instead of standing as a bug of its own: the hero *was*
unbounded, its size decided entirely by photo content with no guard, on a field
every dog in the list view downloads on every scan. Bounding it is right. The
claim that it broke registrations was not.

This is the same error as BUG-004's white-noise sharpness calibration, arrived
at from the opposite end — there, a fixture was too *easy* and hid a real bug;
here, a fixture was too *hard* and invented one. The rule "measure, don't
reason" is necessary and was followed. It is not sufficient: what gets measured
has to be the thing that will actually happen.

## Merging with 2026-07-27-002

The two sessions ran on different machines against the same `main` and both
filed bugs starting at BUG-009. Resolution:

- **Their numbering won**, being pushed first and already referenced by their
  devlog and by `test_bughunt_poc.py`. Mine were renumbered to BUG-025/026/027,
  and every reference in code, tests and docs was chased down.
- **Their dashboard priorities won.** Two S1s confirmed in production
  (unauthorized index endpoints; a per-instance FAISS index under `maxScale=10`)
  outrank everything this session produced, and the "next actions" list now
  leads with them. The deploy-ordering hazard from this session stacks *on top
  of* that, it does not compete with it.
- **Their [BUG-012](../bugs.md) (score can exceed 1.0) became this session's
  responsibility**, because raising `w_breed` from 0 to 0.04 widened the escape
  from 1.06 to 1.10. Fixed here with a clamp in `aggregate()` and a test.
- **Their [BUG-013](../bugs.md) is now slightly worse** and is recorded as such:
  the same weight change widened the band-promotion surface from 0.06 to 0.10.
  Not fixed — the right fix is a policy change (re-rank on the adjusted score,
  band on the raw one) that belongs with their own analysis of it.
- **Their BUG-014 finding partly overlaps this session's assumptions** and was
  left alone: the capture paths do diverge, and they measured the divergence at
  ~0.998 cosine, an order of magnitude below what could flip a band.

## Lessons learned

- **An empty bug list is a statement about the tracker, not about the code.** Eight resolved bugs and 135 green tests coexisted with *nineteen* real defects — three found here, sixteen found the same day by a session I could not see. Two of theirs were S1s live in production. The bugs that get filed are the ones someone tripped over.
- **The best test this session failed for the right reason.** The husky-under-"Mixed or unknown" bug was in code that had already been reviewed and shipped in the same hour. It surfaced because a widget test asserted what a *person would see*, not what the function returned.
- **Measuring beats reasoning, but only when you measure the right thing.** The retraction above is the caveat this project had not yet hit. BUG-004 (blur constant, ~60× wrong), BUG-008 (both band thresholds, unreachable), and today BUG-009 (hero size) and BUG-012 (detector recall) were all invisible to code review and obvious within minutes of running a number. The corollary bit today too: BUG-012's *first* plausible explanation was "the gate threshold is too strict", and reading the detector's raw scores — 0.024, 0.059 — killed that theory immediately. Guessing would have produced a fix that made the gate useless.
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

## Addendum — fixing session 002's sixteen (same session, after the merge)

The merge above surfaced a bug list this session had never seen. Fixing it was
the original ask, so it was done rather than deferred. **Thirteen of sixteen
fixed; three left open with reasons.**

**BUG-009 (S1).** Fixed at two layers on purpose. The route now loads the dog
and requires `registeredBy == uid`, answering 404 rather than 403 so it cannot
be used to enumerate dog ids. More importantly, `storagePath` stopped being a
parameter: `index_photo(dog_id, photo_id)` derives the object path, so index
poisoning has nothing left to travel through *at any layer* — which is why the
session-002 PoC no longer compiles rather than merely failing. That distinction
mattered: the first fix was route-only, and running the PoCs proved it left the
pipeline still exploitable by any other caller.

**BUG-010 (S1) — reduced, not closed, and labelled that way.** A TTL reconcile
bounds staleness to a tunable window instead of "until this instance happens to
restart". It does not make a process-local index correct under autoscaling.
`--max-instances 1` is still the right stopgap and the ADR-0007 amendment is
still unwritten; calling this fixed would be exactly the kind of rounding-off
this project keeps catching itself doing.

**BUG-012 + BUG-013.** Taken together with session 002's own preferred fix
rather than my cheaper clamp: order on the adjusted score, report and band the
raw cosine. The clamp would have hidden BUG-012's symptom and left BUG-013
entirely. The resulting invariant — no soft signal can cross a band boundary —
is now structural, which also retroactively makes `w_breed = 0.04` safe in a way
that choosing a small number never did.

**BUG-011.** The backfill handles legacy inline photos now, but the half worth
more is that it *cannot silently succeed* any more: every skip is counted, named
and returned as a non-zero exit. A safety net that quietly does nothing is worse
than no safety net, because three documents told people to trust it.

**Left open, deliberately:** BUG-017 (orphan Storage objects on a failed
registration batch — needs a cleanup path and a decision about partial state),
BUG-020 (the margin rule is vacuous on a one-dog gallery — arguably the
documented 2026-07-26 behaviour, and changing it is a policy call), BUG-021
(`breedEstimate` instability — genuinely softened now that a registrant-confirmed
`breedLabel` outranks it for both display and ranking, so the remaining harm is
small and the fix is not).

### What this addendum is really about

The session opened by reporting an empty bug list and hunting for its own. That
was honest and it was also nearly useless: three findings, one of them wrong,
against sixteen real ones — two S1s live in production — sitting in a commit on
another machine. The lesson is not "measure more". It is that **`git fetch` is
part of reading the project state**, and this session read `docs/` carefully
while never once checking whether the remote had moved.

## Addendum 2 — deployed from Windows

The owner authorised deploying whatever this machine could reach. It turned out
to reach everything except the device: `gcloud` (authed, `pawid-app-dev2`),
`firebase`, Docker and **application-default credentials** were all present —
so the standing claim that the Windows box is "code + gates + Android smoke"
and that ADC "is not set up on this machine" was simply stale. Worth knowing,
because it was the reason three separate items had been queued for the Mac.

Shipped, in safest-first order, verifying each before the next:

1. **`firestore.rules`** — compiled and released; confirmed by fetching the live
   ruleset back and checking `breedLabel` appears in the shape check and both
   allowlists. This was the session's one real ordering hazard, and it is gone.
2. **AI service** — `gcloud builds submit` → `ai-service:bugfix-44e84dd`,
   deployed as revision `pawid-ai-dev-00011-krw` with **`--max-instances 1`**
   (BUG-010's actual mitigation), confirmed as `maxScale: 1`.
3. **`PIPELINE_VERSION` → `2026-07-c`** — and this one is a lesson. The
   Dockerfile's bumped `ENV` had **no effect**, because the Cloud Run service
   carries an explicit `PIPELINE_VERSION` env var that overrides it. `/healthz`
   cheerfully reported `2026-07-b` on a revision running entirely new code. The
   Dockerfile's `ENV` block is documentation for every variable the service
   overrides, and the service definition is the truth. Fixed with a
   config-only update (revision `pawid-ai-dev-00012-8wk`).
4. **BUG-009's live probe, re-run** with a fresh throwaway anonymous token:
   POST → 404, `../../../etc/passwd` → 404 with the traversal no longer echoed,
   DELETE → 404 (was `200 {"removed":true}`), no-token control still 401. That
   moves BUG-009 to **Resolved** on the evidence it was opened with, rather than
   "fixed in the repo".
5. **`/v1/breed`** — exercised live with two real photographs of one Indian
   Pariah dog: `indie` 0.5626, `indieOrMix: true`, `photosUsed: 2`. Identical to
   the local measurement, which is the useful part — the deployed path and the
   local one agree.
6. **Backfill** — needed `firebase-admin` installed into the local venv (it
   lives in `requirements-ml.txt`, absent from the fast test env). Found **10
   indexable photos where the old code found 3**, including Fofo's inline-base64
   ones, and reported `10 indexed, 0 skipped`, exit 0. BUG-011 closed in the
   data, not just the code.
7. **BUG-010's reconcile, observed in production.** After the backfill, the
   running instance still reported `indexSize: 3`; the first `/v1/analyze` after
   the TTL elapsed took it to **10**, with no restart. The mechanism works. The
   architecture is unchanged, and the ADR-0007 amendment is still owed.

### Two things learned while deploying

- **A successful deploy is not a deployed change.** `PIPELINE_VERSION` reported
  the old value from a new revision because a service-level env var beat the
  image's. Every "verify the deploy" step this project has — `/healthz`,
  `pipelineVersion` in responses — reads a value that a config override can make
  lie. The version was wrong here in a harmless way; it would have been an
  actively misleading trail if anything had gone wrong afterwards.
- **`/v1/healthz`'s `indexSize` is one instance's opinion.** The deploy doc uses
  it as a post-deploy sanity check, and it read `3` while Firestore held 10 —
  right about the process, wrong about the corpus. That is BUG-010's shape
  showing up in the very tool used to check for it.

## Addendum 3 — handover audit before switching machines

Read the docs back the way a fresh Mac session would (CLAUDE.md → git sync →
dashboard → milestone → devlog → open questions) and looked for what would
mislead it. Four things would have.

1. **The app build silently disables the AI.** `AI_BASE_URL` is a compile-time
   `String.fromEnvironment` with **no default**, so a plain `flutter run` yields
   an `AiClient` that short-circuits: no breed suggestion, and scans failing with
   "No AI service configured". That reads exactly like the new feature being
   broken. The exact command existed only in a devlog entry from five sessions
   ago; it is now in the dashboard's action 1, with the reason attached.
2. **A proof-of-concept was labelled with the wrong bug number.**
   `test_bughunt_poc.py`'s header mapped its negative-cosine probe to
   "BUG-016" — a different finding, and one fixed this session. The
   negative-cosine behaviour had **no registry row at all**, so the registry
   read as though it were handled while only a test knew about it. Filed as
   **BUG-028** and the header corrected. An executable proof with no row is a
   bug that looks addressed.
3. **The rules suite would have gone green without covering the change.** It has
   no `breedLabel` case, so 79/79 proves the old access table still holds and
   says nothing about the new field. The dashboard now says so at the point of
   running it, and names the case worth adding. `tools/node_modules` also isn't
   committed, so `npm install` comes first.
4. **`flutter analyze` (unqualified) failed** on an unused import in
   `integration_test/`. The documented gate is `flutter analyze lib`, so this
   was invisible — but a Mac session running the plain command would open on a
   red gate it did not cause. Fixed; the whole repo is clean now, not just `lib`.

None of these were code defects, and all four would have cost the next session
time on a false trail. The handover audit is worth doing as a step, not as a
courtesy — the failure mode it catches is *documentation that is true but
insufficient*, which no test can see.

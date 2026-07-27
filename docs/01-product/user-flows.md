# User Flows

> **Purpose:** Defines the end-to-end user journeys of Version 1 — every screen sequence, branch, and failure path the app must support.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Screens](screens.md) · [Scope V1](scope-v1.md) · [Confidence & Matching](../03-ai/confidence-and-matching.md)

Screen names in `SCREAMING-KEBAB` refer to [Screens](screens.md). The AI behavior behind Flow C is specified in the [Identification Pipeline](../03-ai/identification-pipeline.md); this document owns only the user's experience of it.

## Flow A — First run & account

```
Launch → SPLASH-AUTH-GATE
  ├─ signed in → HOME
  └─ signed out → SIGN-IN
       ├─ "Continue with Google" → account created/linked → HOME
       ├─ email + password → CREATE-ACCOUNT (name, email, password) → HOME
       └─ existing email user signs in → HOME
```

- First-time HOME shows a one-time hint overlay: "Point at a dog and scan."
- Failure paths: no network → inline retry; auth error → human-readable message per [Errors & Logging](../04-engineering/errors-and-logging.md).

## Flow B — Register a dog (deliberate)

Entry: HOME → "Register a dog", or Flow C's no-match handoff (which pre-fills the scan photo).

```
REGISTER-PHOTOS (2–5 body/face shots; camera or gallery; guidance overlay)
  → REGISTER-NOSE (guided macro capture, 1–3 shots; skippable with warning)
  → REGISTER-DETAILS (name required; sex, age band, temperament tags,
                      ear-notch observed?, collar?, notes, optional area)
  → REGISTER-CONFIRM (review card — "This creates Bruno's public profile")
  → creating… (uploads + indexing)
  → DOG-PROFILE (success state: "Bruno now has an identity 🎉")
```

Rules:

- **Duplicate guard:** after the first body photo, the app quietly runs identification; a strong match surfaces "Is this already Bruno?" with the option to open that profile instead of continuing. (Uses the same pipeline as Flow C.)
- Nose print skip is allowed (capture conditions can be impossible) but recorded on the profile as missing, re-addable later.
- Abandoning the wizard discards uploads; nothing partial becomes public.
- Photo requirements & compression: [ADR-0014](../02-architecture/decisions/ADR-0014-client-side-image-compression.md); quality feedback comes from the [quality gate](../03-ai/identification-pipeline.md#stage-1--detection--quality-gate).

## Flow C — Scan a dog (the core loop)

```
HOME → SCAN-CAMERA (full-screen viewfinder, single capture)
  → uploading/analyzing (≤10s target; progress states: "Looking for the dog…")
  → SCAN-RESULT, one of five:

  [HIGH confidence]   "Meet Bruno." → profile card → tap → DOG-PROFILE
                      escape hatch: "Not this dog?" → candidate list / register

  [MID confidence]    "Is it one of these?" → top-3 candidate cards
                      ├─ user picks one → DOG-PROFILE (confirmation recorded on the scan)
                      └─ "None of these" → no-match state

  [LOW / weak]        "Closest we know" → nearest dog's card, labelled "N% similar"
                      + "We may not know this dog yet." → "Register this dog"
                      → Flow B with scan photo pre-filled → their profile
                      (never a dead end — ADR-0019)

  [NO MATCH]          only when nothing is registered to compare against:
                      "No dogs to compare with yet." → "Register this dog"

  [REJECTED/ERROR]    quality gate failed ("No dog found" / "Too blurry / too far")
                      → retake tips → SCAN-CAMERA
                      network/service error → retry; service cold start → patient
                      message ("Waking up the dog finder…")
```

- Every scan (any outcome) is recorded to Scan History ([data model → scans](../02-architecture/data-model.md#scans)).
- Confidence bands and thresholds: [ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md); wording here is the UX contract for each band.
- Multi-dog frames: the user is guided to frame one dog; the pipeline uses the most prominent detection ([Known Limitations](../07-tracking/known-limitations.md)).

## Flow D — Meet a dog (profile)

```
DOG-PROFILE (from scan, My Dogs, or Scan History)
  = identity header (photo, name, "Indie · adult · ear-notched ✂️")
  + temperament tags + notes
  + breed estimate ("Looks mostly Indie") → BREED-INFO (expandable)
  + interaction advice (safety-first, from Breed Knowledge Base)
  + registered-by attribution (display name only) + date
  [registrant only:] Edit details / add photos / re-capture nose print
```

- Safety banner logic (e.g. temperament `avoid` tag → prominent caution) is owned by the [Breed Knowledge Base](../03-ai/breed-knowledge-base.md) content rules.

## Flow E — My dogs & scan history

```
HOME → MY-DOGS (grid of dogs I registered) → DOG-PROFILE
HOME → SCAN-HISTORY (my scans, newest first: thumbnail, outcome, dog if matched)
       → DOG-PROFILE (for matched scans)
```

## Flow F — Account management

```
HOME → SETTINGS
  ├─ display name edit
  ├─ sign out → SPLASH-AUTH-GATE
  └─ delete account → confirm (type DELETE) → account + private data removed;
     registered dog profiles persist unattributed ("a neighbor") → SIGN-IN
```

Deletion semantics are defined in [F-014](../05-planning/features/F-014-account-management.md) and [Security](../02-architecture/security.md#data-deletion).

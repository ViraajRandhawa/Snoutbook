# Screen Specifications

> **Purpose:** Specifies every Version 1 screen — its job, contents, states, and navigation — as the single UX reference for implementation.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [User Flows](user-flows.md) · [Frontend Architecture](../02-architecture/frontend.md)

Eleven screens total. Flows between them are owned by [User Flows](user-flows.md); visual identity decisions (theme, type) are made during M1 and recorded here when settled. Every screen must implement **loading / empty / error** states per [Errors & Logging](../04-engineering/errors-and-logging.md) — omissions are bugs, not polish.

## Conventions

- Navigation is a shallow stack from HOME; no bottom tab bar in V1 (three destinations don't justify one — revisit if V2 adds surface area).
- All copy uses the humble-machine voice ([Principle 5](product-principles.md#5-honest-machine-humble-claims)): "Looks mostly Indie," never "Breed: Indie."

## S-01 · SPLASH-AUTH-GATE

- **Job:** Route by auth state; brand moment ≤ 1s.
- **Contents:** Logo, loading indicator.
- **Nav:** → HOME (signed in) / → SIGN-IN.

## S-02 · SIGN-IN

- **Job:** Get the user in with minimum friction.
- **Contents:** Logo + one-line promise ("Every dog deserves a name"); Google sign-in button; email + password fields; "Create account" link; forgot-password link.
- **States:** submitting; auth errors inline (wrong password, no network).
- **Nav:** → HOME / → CREATE-ACCOUNT.

## S-03 · CREATE-ACCOUNT

- **Job:** Email-path registration.
- **Contents:** Display name, email, password (min 8 chars); terms/safety acknowledgement line.
- **Nav:** → HOME on success.

## S-04 · HOME

- **Job:** Put scanning one tap away; everything else secondary.
- **Contents:** Dominant **Scan** button (≥ 50% of visual weight); secondary "Register a dog"; tertiary entries My Dogs, Scan History, Settings; first-run hint overlay (once).
- **States:** none (static hub); offline banner if no connectivity.
- **Nav:** → S-05 / S-08 / S-09 / S-10 / S-11.

## S-05 · SCAN-CAMERA

- **Job:** One good photo of one dog, fast.
- **Contents:** Full-screen viewfinder; capture button; gallery-pick alternative; framing guide ("one dog, fill the frame"); flash toggle.
- **States:** camera permission denied (explainer + settings deep-link).
- **Nav:** capture → S-06 (analyzing).

## S-06 · SCAN-RESULT

- **Job:** Deliver the verdict in the right emotional register for each band.
- **Contents by state** (bands per [ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md)):
  - **HIGH:** hero card — photo, "Meet **Bruno**", key facts line; tap → S-08. Escape: "Not this dog?" → candidate list → no-match path.
  - **MID:** "Is it one of these?" — up to 3 candidate cards (photo, name, area); "None of these" → no-match block.
  - **NO-MATCH:** warm empty state — "Nobody knows this dog yet"; CTA "Give them a name" → registration wizard with scan photo pre-filled.
  - **REJECTED:** reason + retake tips ("Get closer", "Hold steady") → back to S-05.
  - **ANALYZING (transient):** staged progress copy ("Looking for the dog… reading their features…"); cold-start variant ("Waking up the dog finder…") after 5 s.
- **Nav:** → S-08 / → registration wizard / → S-05.

## S-07 · REGISTRATION WIZARD (three steps, one route)

Steps share a progress header (1 Photos · 2 Nose · 3 Details) and a persistent draft (abandonment discards uploads).

- **S-07a REGISTER-PHOTOS:** 2–5 shots, camera/gallery; thumbnails with per-photo quality feedback from the [quality gate](../03-ai/identification-pipeline.md#stage-1--detection--quality-gate); duplicate-dog guard result surfaces here ("Is this already Bruno?").
- **S-07b REGISTER-NOSE:** guided macro capture (close-up frame overlay, "fill the circle with the nose"); 1–3 shots; **Skip** allowed with warning copy; capture tips (daylight, steady, ~10 cm).
- **S-07c REGISTER-DETAILS:** name (required); sex (unknown/male/female); age band (puppy/adult/senior/unknown); temperament tags (multi-select controlled vocab: friendly, shy, playful, food-loving, keeps-distance, avoid); ear-notch observed? (yes/no/not sure, with inline "what's this?" explainer); collar? ; notes (280 chars); optional area (neighborhood-level picker, "helps tell similar dogs apart").
- **S-07d REGISTER-CONFIRM:** review card exactly as the public profile will appear; "Creates a public profile anyone can discover"; Create button → progress → S-08 success state.

## S-08 · DOG-PROFILE

- **Job:** The "meet" in *See → Scan → Meet* — a dog worth knowing, at a glance.
- **Contents:** photo header (swipeable gallery); name + identity line ("Indie · adult · ear-notched ✂️"); temperament tag chips (`avoid` renders as a prominent caution banner); notes; **breed estimate block** ("Looks mostly Indie") → expands to breed info + interaction advice (content from [Breed Knowledge Base](../03-ai/breed-knowledge-base.md), safety advice always visible before fun facts); registered-by attribution (display name or "a neighbor") + date; nose-print status (registrant only).
- **Registrant controls:** edit details, add photos, re-capture nose print.
- **States:** loading skeleton; dog-not-found (deleted) fallback.

## S-09 · MY-DOGS

- **Job:** The dogs I've given identities to.
- **Contents:** grid cards (photo, name, area); count header ("You've named 4 dogs").
- **Empty state:** "No dogs yet — meet one? 🐾" → Scan.

## S-10 · SCAN-HISTORY

- **Job:** Dogs I've met (private).
- **Contents:** reverse-chronological rows: scan thumbnail, date, outcome chip (Met Bruno / Unknown dog / Rejected); matched rows tap → S-08.
- **Empty state:** "Your first scan is waiting."

## S-11 · SETTINGS

- **Job:** Account control, honest and boring.
- **Contents:** display name edit; signed-in identity; sign out; **Delete account** (confirm by typing DELETE; explains that dog profiles persist unattributed — per [F-014](../05-planning/features/F-014-account-management.md)); app version; links: safety disclaimer, privacy note.

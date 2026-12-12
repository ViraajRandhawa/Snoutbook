# Screen Specifications

> **Purpose:** Specifies every Version 1 screen — its job, contents, states, and navigation — as the single UX reference for implementation.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [User Flows](user-flows.md) · [Frontend Architecture](../02-architecture/frontend.md)

Eleven screens total. Flows between them are owned by [User Flows](user-flows.md); visual identity decisions (theme, type) are made during M1 and recorded here when settled. Every screen must implement **loading / empty / error** states per [Errors & Logging](../04-engineering/errors-and-logging.md) — omissions are bugs, not polish.

## Conventions

- Navigation is a shallow stack from HOME; no bottom tab bar in V1 (three destinations don't justify one — revisit if V2 adds surface area).
- All copy uses the humble-machine voice ([Principle 5](product-principles.md#5-honest-machine-humble-claims)): "Looks mostly Indie," never "Breed: Indie."
- **Voice (set 2026-11-13, replaces the 2026-08-01 "warm and neighbourly" rule):** warm without being awkward: a kind neighbour who knows dogs, talking to you. Say only what the screen needs. Use "you" and contractions; call a dog "them" or by name when the screen knows it. Headlines can sound human ("We know this dog", "We don't know this one yet"). Empty states say what to do next; errors open with a short "Sorry" where it fits and never blame the user. Buttons say what they do. One term per thing: **dog, register, scan, nose print, photo**. Never claim a nose print identifies a dog (ADR-0009: stored now, matched later). No wordplay or cute names (friend/pup/pack), no emoji in text, no taglines, no em-dash tails; at most one exclamation mark (after a successful registration); sentence case. Indian/British spelling (*neighbour*, *sterilised*, *recognise*). Safety, privacy, deletion and legal text stays, said plainly. Rationale: [decision log](../07-tracking/decision-log.md) 2026-11-13.
- **Warmth never buys certainty.** The scan's three result states must stay distinguishable — `match` may assert, `mid` asks a question, `weak` is a shrug. A cuter word that quietly upgrades a maybe into a yes is a Principle 5 violation, not a copy improvement.

## Visual identity (settled 2026-07-15)

The M1 visual-identity minimum, as shipped (decision-log 2026-07-15 "cozy/cute"; recorded here 2026-07-17). Source of truth in code: `app/lib/core/theme/` — nothing outside it hardcodes a color.

- **Palette (warm, light-only in V1):** primary *honey* amber on *cream* ground; secondary *sage* green; tertiary *blush* terracotta; text *cocoa* on cream, *mocha* for secondary text; each accent has a `…Soft` container tint. Error pair is Material's warm red on `#FFDAD5`.
- **Type scale:** Material 3 defaults with **Quicksand** for display/headline/title (friendly, rounded) and **Nunito** for body/label; fetched via `google_fonts` with graceful system-font fallback.
- **Geometry:** generous radii (cards 26, fields 22, buttons 20, chips fully round); soft warm shadow (`kCozyShadow`) instead of Material grey elevation; spacing steps 6/10/16/22/30.
- **Voice in visuals:** emoji as room/hint glyphs (no icon fonts for personality surfaces); copy follows the plain voice above (emoji glyphs stay until the UI redesign; no emoji inside text).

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
- **Contents:** Dominant **Scan** button (≥ 50% of visual weight); secondary "Register a dog"; tertiary entries Paw Pack Chats, "My dogs", Scan History, Settings. No greeting and no first-run hint (removed 2026-11-13: the cards say the same thing).
- **States:** none (static hub); offline banner if no connectivity.
- **Nav:** → S-05 / S-08 / S-09 / S-10 / S-11 / S-12.
- **Note:** chats sit *below* the scan hero, never above it — [Principle 3](product-principles.md#3-the-scan-is-the-product) ([ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md)).

## S-05 · SCAN-CAMERA

- **Job:** One good photo of one dog, fast.
- **Contents:** Full-screen viewfinder; **dog-nose alignment reticle** (nose outline + nostril/philtrum hints) with a steadiness ring; capture button; gallery-pick alternative; framing guide.
- **Auto-capture:** when the scene holds still inside the reticle, the ring fills and the frame freezes itself, then scans. The trigger is **frame-to-frame stillness, not nose detection** — no on-device detector exists yet (F-008/M2 · [TD-BETA-NOSE](../07-tracking/tech-debt.md)). Copy says "hold steady", **never** "nose detected"; that wording is a correctness requirement, not a style choice ([Principle 5](product-principles.md#5-honest-machine-humble-claims)). Nose *matching* stays out of V1 regardless ([ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md)).
- **States:** camera permission denied (explainer + gallery fallback); no camera; camera failed (retry + gallery). The manual shutter is always available — auto-capture is an assist, never a cage.
- **Nav:** capture → S-06 (analyzing).

## S-06 · SCAN-RESULT

- **Job:** Deliver the verdict in the right emotional register for each band.
- **Contents by state** (bands per [ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md)):
  - **HIGH:** hero card — photo, "Meet **Bruno**", key facts line; tap → S-08. Escape: "Not this dog?" → candidate list → no-match path.
  - **MID:** "Is it one of these?" — up to 3 candidate cards (photo, name, area); "None of these" → no-match block.
  - **LOW (weak):** the scan never dead-ends ([ADR-0020](../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md)) — "Closest we know" + the nearest dog's card labelled `N% **similar**` (not "match"), then the hedge "We may not know this dog yet…" and CTA "Register this dog". The wording is the safety mechanism at this band, not decoration: it must read as a shrug, never as an identification.
  - **NO-MATCH (empty gallery only):** warm empty state — "No dogs to compare with yet"; CTA → registration wizard with scan photo pre-filled.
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
- **Contents:** display name edit; signed-in identity; sign out; **Delete account** (confirm by typing DELETE; explains that dog profiles persist unattributed **and that chat messages persist de-attributed** — per [F-014](../05-planning/features/F-014-account-management.md) / [Security § Data deletion](../02-architecture/security.md#data-deletion)); app version; links: safety disclaimer, privacy note, house rules (S-14).

## S-12 · PAW-PACK-CHATS (room list)

Added by [ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) ([F-015](../05-planning/features/F-015-paw-pack-chats.md)). Replaced the beta's browse-all "Community dogs" directory.

- **Job:** Find the room for your kind of dog.
- **Contents:** the seeded room set (emoji, name, one-line description) in fixed `sortOrder`; a house-rules note; app-bar link to S-14.
- **States:** loading; error ("Couldn't fetch the packs"); empty ("No packs yet" — rooms are maintainer-seeded).
- **Nav:** room → S-13 · house rules → S-14.
- **Forbidden here:** member counts, "active now", unread badges, ranked/most-active ordering — all engagement mechanics ([ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) invariants 1 & 4).

## S-13 · PAW-PACK-ROOM

- **Job:** Talk to people looking after the same kind of dog.
- **Contents:** chronological messages (oldest → newest); author name on the first of a run; own messages right-aligned; composer with "Posting as <name>"; long-press actions.
- **Actions:** own message → **delete** (tombstone). Someone else's → **report** (reason sheet) · **block** (client-side mute, silent to the blocked person).
- **States:** loading; error; empty ("Nobody's said anything yet"); signed-out (composer replaced by an explainer — chat needs a real identity, [TD-BETA-AUTH](../07-tracking/tech-debt.md)); tombstone renders "message deleted", never the old body.
- **Forbidden here:** reactions/likes, reply threads, read receipts, message editing, tappable author → profile, any DM entry point ([ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) invariants 1–3). A dog profile never gets a comment box (invariant 5).

## S-14 · HOUSE-RULES (code of conduct)

- **Job:** Say how we talk here, before someone gets hurt.
- **Contents:** five plain-language rules — be kind; **never call a dog safe for someone else** ([Principle 2](product-principles.md#2-safety-before-delight): the product refuses to make that claim, so users must not make it *for* it); vets over guesses; keep private things private; no harassment/hate/spam. Plus how report/block work and that a human reads reports.
- **Reachable from:** every chat surface (S-12, S-13) and Settings. Required by both app stores for a UGC surface.

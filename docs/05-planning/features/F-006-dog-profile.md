# F-006: Dog Profile Screen

> **Purpose:** Specifies the dog profile — the "Meet" in See → Scan → Meet — rendering a dog's identity, and the registrant's editing surface.
> **Class:** Living · **Status:** Active — code complete 2026-07-17; on-device side-by-side check (DoD) outstanding
> **Milestone:** [M1](../milestones/M1-registration.md) · **Priority:** P1 · **Complexity:** M · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [S-08](../../01-product/screens.md#s-08--dog-profile) · [Flow D](../../01-product/user-flows.md#flow-d--meet-a-dog-profile) · [Data Model](../../02-architecture/data-model.md#dogsdogid)

## Purpose

The payoff screen: everything registration captured, presented as *someone worth meeting*. In M1 it renders identity + details; M3 makes it the scan destination; M4 adds the knowledge layer ([F-012](F-012-breed-knowledge.md) extends this screen, doesn't replace it).

## User story

As anyone who encounters a dog's profile, I want to see at a glance who this dog is — name, face, temperament, ear-notch status — so the dog stops being anonymous; as its registrant, I want to keep those details current.

## Scope

**In (M1):** photo gallery header, identity line, temperament chips (incl. `avoid` caution banner), notes, ear-notch/collar display, attribution + date, nose-status nudge (registrant), edit mode (details + add photos + re-capture nose), loading/skeleton + not-found states, breed *estimate line placeholder* (renders once M2 writes estimates).
**Out:** breed knowledge block & advice ([F-012](F-012-breed-knowledge.md)), any social surface (never — [Principle 1](../../01-product/product-principles.md#1-identity-not-social)).

## Dependencies

- Requires: [F-003](F-003-dog-registration.md) (dogs to show)
- Required by: [F-011](F-011-scan-and-identify.md) (scan destination), [F-012](F-012-breed-knowledge.md), [F-013](F-013-my-dogs-and-history.md)

## UX references

[S-08](../../01-product/screens.md#s-08--dog-profile) · [Flow D](../../01-product/user-flows.md#flow-d--meet-a-dog-profile)

## Tasks

- [x] **F006-T1** — Dog repository read path (doc + photos stream → `Dog`/`DogPhotoDoc` domain models); route `/dog/:dogId` *(S)* — done 2026-07-17
- [x] **F006-T2** — Profile presentation: swipeable gallery from photo docs (hero fallback for pre-wizard dogs), `identityLine()` composition (graceful with unknowns; breed joins at M2), chips, notes, attribution with “a neighbour” fallback *(M)* — done 2026-07-17
- [x] **F006-T3** — `avoid` caution banner precedence (first element after the name row) *(S)* — done 2026-07-17
- [x] **F006-T4** — Registrant controls: edit sheet (shared `ChoiceField` widgets with F-003), add photos (F-004 pipeline), nose re-capture nudge (F-005); invisible to non-registrants — and denied by rules regardless *(M)* — done 2026-07-17
- [x] **F006-T5** — States: loading, designed not-found/error fallback, archived badge, image `errorBuilder` placeholders *(S)* — done 2026-07-17
- [x] **F006-T6** — Tests: identity-line permutation units; registrant vs. visitor renders; avoid banner; “a neighbor” attribution; not-found state *(M)* — done 2026-07-17

## Acceptance criteria

- [ ] AC1: A registered dog's profile shows all captured data correctly on another user's device; registrant sees edit controls, visitor doesn't (and rules block the visitor regardless).
- [x] AC2: `avoid`-tagged dog → caution banner is the most prominent element after the name — widget-tested 2026-07-17.
- [x] AC3: Bad-id routes land on the designed not-found state, not an error screen — widget-tested 2026-07-17 (archived dogs stay reachable with a badge, per data-model).
- [ ] AC4: Edits persist and re-render live; added photos appear in the gallery.
- [x] AC5: Dog with `registeredBy` removed shows “Registered by a neighbor” (the policy’s and the stored spelling, 2026-12-02) — widget-tested 2026-07-17.

## Definition of Done

Standard DoD + a side-by-side check on a real device: does this profile make a stranger *want to meet this dog*? (Subjective, but it's the product — note the verdict in the devlog.)

## Risks & mitigations

Profile feeling like a database record instead of an introduction → the M1 milestone-level visual-identity pass lands here first; copy review against the [humble-voice rules](../../01-product/screens.md#conventions).

## Expected outcome

"Meet Bruno" has a destination worthy of the moment — informative at a glance, safety-honest, and maintained by the person who cares.

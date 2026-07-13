# F-006: Dog Profile Screen

> **Purpose:** Specifies the dog profile — the "Meet" in See → Scan → Meet — rendering a dog's identity, and the registrant's editing surface.
> **Class:** Living · **Status:** Planned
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

- [ ] **F006-T1** — Dog repository read path (doc + photos stream → domain model); route `/dog/:dogId` *(S)*
- [ ] **F006-T2** — Profile presentation: gallery header (swipeable), identity line composition ("Indie · adult · ear-notched ✂️" — graceful with missing fields), chips, notes, attribution ("a neighbor" when `registeredBy` absent) *(M)*
- [ ] **F006-T3** — `avoid` caution banner precedence (renders above everything content-related) *(S)*
- [ ] **F006-T4** — Registrant controls: edit details form (reuses F-003's field widgets), add photos (F-004), re-capture nose (F-005); controls invisible to non-registrants *(M)*
- [ ] **F006-T5** — States: loading skeleton, dog-not-found/archived fallback, image load failures → placeholders *(S)*
- [ ] **F006-T6** — Tests: identity-line composition units (missing-field permutations); widget tests for registrant vs. visitor render; not-found state *(M)*

## Acceptance criteria

- [ ] AC1: A registered dog's profile shows all captured data correctly on another user's device; registrant sees edit controls, visitor doesn't (and rules block the visitor regardless).
- [ ] AC2: `avoid`-tagged dog → caution banner is the most prominent element after the name.
- [ ] AC3: Deleted/archived/bad-id routes land on the designed not-found state, not an error screen.
- [ ] AC4: Edits persist and re-render live; added photos appear in the gallery.
- [ ] AC5: Dog with `registeredBy` removed shows "Registered by a neighbor".

## Definition of Done

Standard DoD + a side-by-side check on a real device: does this profile make a stranger *want to meet this dog*? (Subjective, but it's the product — note the verdict in the devlog.)

## Risks & mitigations

Profile feeling like a database record instead of an introduction → the M1 milestone-level visual-identity pass lands here first; copy review against the [humble-voice rules](../../01-product/screens.md#conventions).

## Expected outcome

"Meet Bruno" has a destination worthy of the moment — informative at a glance, safety-honest, and maintained by the person who cares.

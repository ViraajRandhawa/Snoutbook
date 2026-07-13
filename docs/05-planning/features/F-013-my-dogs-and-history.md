# F-013: My Dogs & Scan History

> **Purpose:** Specifies the two private memory lists — dogs I've registered, dogs I've met — closing the discovery loop.
> **Class:** Living · **Status:** Planned
> **Milestone:** [M4](../milestones/M4-knowledge-and-history.md) · **Priority:** P2 · **Complexity:** S · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [Flow E](../../01-product/user-flows.md#flow-e--my-dogs--scan-history) · [S-09/S-10](../../01-product/screens.md#s-09--my-dogs) · [Data Model](../../02-architecture/data-model.md#scansscanid)

## Purpose

Identity needs memory to matter: "the dogs I've named" and "the dogs I've met" turn one-off scans into an accumulating relationship with a neighborhood. Deliberately minimal — private lists, no feed, no social surface ([Scope boundary ruling](../../01-product/scope-v1.md#boundary-rulings)).

## User story

As a returning user, I want to revisit the dogs I've registered and the dogs I've met, so my phone remembers my neighborhood's dogs even when I forget a name.

## Scope

**In:** My Dogs grid (query `dogs.registeredBy == me`, count header), Scan History list (query `scans.scannedBy == me`, newest first: thumbnail, date, outcome chip; matched rows → profile), both empty states, home entries.
**Out:** search/filter/sort (pilot volumes don't need them), any public visibility of either list, sighting timelines ([Future Ideas](../../01-product/future-ideas.md) — privacy design pending).

## Dependencies

- Requires: [F-003](F-003-dog-registration.md) (dogs exist), [F-011](F-011-scan-and-identify.md) (scan records exist), [F-006](F-006-dog-profile.md) (destination)
- Required by: —

## Tasks

- [ ] **F013-T1** — Repositories: my-dogs query stream; my-scans query stream (paginated at 50 — cheap future-proofing, trivial now) *(S)*
- [ ] **F013-T2** — S-09 My Dogs: grid cards (photo/name/area), count header, empty state → Scan CTA *(S)*
- [ ] **F013-T3** — S-10 Scan History: rows with outcome chips ("Met Bruno" / "Unknown dog" / "Rejected"), matched-row navigation, empty state *(S)*
- [ ] **F013-T4** — Scan-photo thumbnails from `scans/` storage (owner-read rules already cover; placeholder when photo absent) *(S)*
- [ ] **F013-T5** — Tests: outcome-chip mapping units (every outcome value renders); widget tests incl. empty states *(S)*

## Acceptance criteria

- [ ] AC1: After registering 2 dogs and scanning 3 (one match, one unknown, one rejected), both lists show exactly the right rows with correct chips and dates.
- [ ] AC2: Tapping a matched history row opens that dog's profile; unknown/rejected rows are inert (no dead navigation).
- [ ] AC3: Another account sees neither list's content (rules re-verified from the UI path).
- [ ] AC4: Fresh account: both empty states render with their designed copy.
- [ ] AC5: A dog archived after being scanned still renders its history row; navigation lands on the not-found/archived fallback gracefully.

## Definition of Done

Standard DoD ([template](../../00-meta/templates/template-feature.md#definition-of-done)) + feature index/M4 updated.

## Risks & mitigations

Scope creep toward feed-like features ("what's new near me") → [Principle 1](../../01-product/product-principles.md#1-identity-not-social) is the wall; anything social goes to Future Ideas.

## Expected outcome

The app remembers your neighborhood's dogs with you — quietly, privately — and returning users have a reason to return (the ≥ 10 returning-scanners metric watches this).

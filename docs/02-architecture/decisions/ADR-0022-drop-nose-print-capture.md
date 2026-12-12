# ADR-0022: Stop collecting nose prints

> **Purpose:** Records the owner's decision to remove nose-print capture from the app, and what is deliberately left in place.
> **Class:** Permanent · **Status:** Accepted · **Supersedes:** [ADR-0009](ADR-0009-nose-print-capture-now.md) (its capture decision; nose matching was never built)
> **Up:** [ADR Index](README.md) · **Related:** [Identification Pipeline](../../03-ai/identification-pipeline.md) · [Data Model](../data-model.md) · [Scope V1](../../01-product/scope-v1.md)

## Decision

The app no longer asks for nose prints anywhere (owner's call, 2026-11-13: "drop it, unnecessary overcomplication").

- Registration is three steps: photos → details → confirm. The nose step (S-07b), its skip dialog and its summary row are gone.
- The dog profile no longer nudges the registrant to add a nose print.
- The scan viewfinder frames the whole dog instead of drawing a nose outline. The AI service detects and crops the dog (pipeline stage 1), and a nose close-up fails that detector, so the old outline worked against the scan.
- New dogs are written without `nosePrintStatus`; `firestore.rules` already allows the field to be absent.

## Left in place on purpose

- Stored nose photos (`type: nose` photo docs, `dogs/{dogId}/nose/…` in Storage) and existing `nosePrintStatus` values are not deleted or migrated. The profile gallery still filters out `type: nose`.
- `firestore.rules` and `storage.rules` still accept nose data. Tightening them needs a rules deploy, which is a separate decision.
- The AI service never used nose photos (ADR-0009), so it does not change.

## Why

Nose prints were stored for a matcher that does not exist, and the step cost every registration a fiddly macro shot plus a dialog explaining that the shot did nothing yet. Scanning and registration both run on body/face photos.

## Consequences

- Registration is shorter and has no step that only serves a future feature.
- If nose matching is ever built, capture comes back under a new ADR, and dogs registered from 2026-11-13 will have no nose data.
- Docs that still describe the nose step (screens S-07b, F-003/F-005, scope, data model) are out of date until a docs sweep updates them.

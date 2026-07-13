# ADR-0012: Dog profiles are public-read; registrants are minimally exposed

> **Purpose:** Records the privacy model: dog identities belong to the neighborhood and are world-readable, while the humans around them stay minimally visible.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Security](../security.md) · [Product Principles](../../01-product/product-principles.md) · [Data Model](../data-model.md)

## Decision

Dog documents, their photos (including nose prints), and breed content are readable by anyone, without ownership gates. Human exposure is capped at: registrant's display name on the profile ("Registered by Priya"), removable by account deletion ("a neighbor"). Editing stays registrant-only in V1. All uploads are EXIF/GPS-stripped; dog location exists only as an optional coarse (≈ 4.9 km geohash-5) area.

## Context

The product *is* public discovery: a stranger scans a dog and must be allowed to meet it — any access gate on dog profiles contradicts the core loop. The privacy question is therefore entirely about the *humans*: registrants (a caretaker's regular presence near a dog approximates their home location) and bystanders in photos.

## Alternatives considered

### Option A — Public dogs, minimal human linkage (chosen)

- **Pros:** Core loop works for every user including future web/NGO surfaces; community-asset framing matches reality (nobody owns a street dog); simple rules with no sharing model to build.
- **Cons:** Scrapable corpus of dog photos/locations (accepted — it's the product's premise); registrant display name is still a (chosen, pseudonymizable) exposure.

### Option B — Profiles visible only to registered users (rejected)

- **Pros:** Slightly smaller scraping surface.
- **Cons:** Kills zero-friction discovery and future share links; a sign-in wall before "Meet Bruno" guts the magic moment; protects little (registration is free).

### Option C — Owner-style private profiles with sharing (rejected)

- **Pros:** Familiar pet-app model.
- **Cons:** Wrong ontology — community dogs have no owner; sharing mechanics are social-network machinery ([Principle 1](../../01-product/product-principles.md#1-identity-not-social)).

## Trade-offs accepted

Public data is public: we accept scraping and third-party reuse of dog profiles. Coarse location is a deliberate ceiling on what "public" can reveal — there is **no** fine location and no sighting timeline in V1 (the timeline idea's privacy design lives in [Future Ideas](../../01-product/future-ideas.md)).

## Reasoning

"A dog's identity belongs to the neighborhood" ([Principle 6](../../01-product/product-principles.md#6-a-dogs-identity-belongs-to-the-neighborhood)) is the product's ontology; the access model should state it. Every human-privacy protection is then engineered *around* that public core: EXIF stripping, geohash coarseness, display-name-only attribution, deletion-to-anonymous.

## Consequences & long-term implications

Security rules are simple (public read, narrow writes — [Security](../security.md#authorization-firestore--storage-rules)); web read-only surfaces become trivial later; community editing (multiple caretakers) is anticipated but deferred — V1's registrant-only writes are a simplification, not a philosophy.

## Reversibility

**Reversible with effort** (rules could gate reads later, but published data must be assumed copied — reversal protects only future data). The minimal-human-linkage half is the part to defend permanently.

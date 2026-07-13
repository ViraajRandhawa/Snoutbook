# ADR-0004: Firebase as the entire backend (no custom server, no Cloud Functions in V1)

> **Purpose:** Records the decision to use Firebase Auth + Firestore + Cloud Storage as the complete backend, with clients talking to it directly.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Backend Architecture](../backend.md) · [Security](../security.md) · [ADR-0005](ADR-0005-standalone-ai-service.md)

## Decision

Firebase provides identity, data, files, and authorization. The app reads/writes Firestore directly under security rules. No custom API server and no Cloud Functions in V1; the AI service exists only for inference.

## Context

Solo developer; product needs auth, a document store, and image storage — all commodity. Every hour spent on backend plumbing is an hour not spent on the identification loop, which is the actual bet ([Goals](../../01-product/goals-and-metrics.md)).

## Alternatives considered

### Option A — Firebase BaaS, direct client access (chosen)

- **Pros:** Auth/Firestore/Storage integrate natively with Flutter; security rules replace a whole authorization layer; offline cache for free; generous free tier fits the pilot ([Costs](../../06-operations/costs.md)); zero servers to operate besides the AI service.
- **Cons:** Vendor lock-in (rules, SDKs, data model idioms); rules are a real language to get right; no relational queries; costs scale with reads if the app is chatty.

### Option B — Custom backend (FastAPI + Postgres) fronting everything (rejected)

- **Pros:** Full control, SQL, no lock-in, one mental model with the AI service.
- **Cons:** We'd own auth, storage signing, migrations, hosting, backups, and an API layer for CRUD that Firebase gives free — weeks of undifferentiated work before the first dog is scanned.

### Option C — Supabase (rejected, narrowly)

- **Pros:** Postgres + auth + storage, open-source posture, could even host pgvector for embeddings.
- **Cons:** Flutter SDK and ecosystem maturity behind FlutterFire (especially offline behavior); one more unknown platform to learn while the AI side already carries the project's novelty budget.

## Trade-offs accepted

Lock-in and rules-language complexity, accepted consciously: the data model is small and exportable, and rules are tested in the emulator ([Testing Strategy](../../04-engineering/testing-strategy.md)).

**Why no Cloud Functions:** V1 has no invariant that an untrusted client + rules + the AI service can't enforce. Adding a Functions runtime means a third deploy target and cold-start debugging for zero current benefit. Revisit trigger: server-side logic we can't trust clients with (moderation, community edits, notifications).

## Reasoning

Firebase converts undifferentiated backend work into configuration, letting the project's complexity budget concentrate on the one hard thing: visual re-identification ([Principle 8](../../01-product/product-principles.md#8-simple-enough-to-maintain-alone)).

## Consequences & long-term implications

The AI service becomes the only custom server ([ADR-0005](ADR-0005-standalone-ai-service.md)); Firestore's canonical role extends to embeddings ([ADR-0007](ADR-0007-faiss-firestore-canonical.md)); an eventual migration would be a real project — the Data Model doc keeps schemas explicit to keep that door visible.

## Reversibility

**Reversible with effort** (data export + auth migration are supported paths, but SDK coupling is pervasive). Trigger: relational needs, cost curve at scale, or Functions-shaped requirements accumulating.

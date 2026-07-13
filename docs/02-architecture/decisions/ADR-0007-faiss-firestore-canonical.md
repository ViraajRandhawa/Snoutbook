# ADR-0007: FAISS in-process with Firestore as the canonical embedding store

> **Purpose:** Records the decision to store embeddings canonically in Firestore and treat the FAISS index as a disposable in-memory structure rebuilt at service start.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Embedding & Search](../../03-ai/embedding-and-search.md) · [Data Model](../data-model.md) · [ADR-0013](ADR-0013-cloud-run-hosting.md)

## Decision

Every photo embedding is written to its Firestore photo document (`embedding`, `embeddingModelId`). The AI service holds a FAISS `IndexFlatIP` (+ ID map) **in memory only**: rebuilt from Firestore on startup, updated incrementally on index/delete calls, never persisted as a file.

## Context

V1 scale: a successful pilot is ~50–500 dogs × 2–5 photos ⇒ ≤ a few thousand 384-d vectors — trivially small. But the pipeline will churn (embedder swaps require full re-embeds, [ADR-0006](ADR-0006-pretrained-models-only.md)), hosting is scale-to-zero Cloud Run (instances appear and vanish, [ADR-0013](ADR-0013-cloud-run-hosting.md)), and state that exists in exactly one place is the simplest state to keep correct.

## Alternatives considered

### Option A — Firestore canonical + rebuilt in-memory FAISS (chosen)

- **Pros:** Single source of truth (index can never be "the truth that got lost"); startup rebuild ≈ one Firestore collection-group query + `index.add()` — seconds at V1 scale; no index-file versioning/migration problem; crash/redeploy safe by construction; multiple instances each rebuild identically.
- **Cons:** Startup cost grows with corpus (fine ≤ ~100k vectors); Firestore reads on every cold start; brief staleness window across concurrent instances (converges on next boot).

### Option B — Persist the FAISS file to GCS, load on boot (rejected for V1)

- **Pros:** Faster starts at large scale; fewer Firestore reads.
- **Cons:** Two stores that can disagree (file vs. Firestore) — now we own sync, versioning, and corruption recovery; solves a scale problem we don't have.

### Option C — Managed vector DB (Pinecone/Qdrant Cloud/Vertex Vector Search) (rejected for V1)

- **Pros:** Real ANN infrastructure, filtering, no rebuild logic.
- **Cons:** Monthly cost alone busts the [pilot budget](../../06-operations/costs.md); another external dependency + secret; capabilities (ANN at millions of vectors) irrelevant at our scale — brute-force exact search is both simpler *and more accurate*.

## Trade-offs accepted

Cold starts pay a rebuild (bounded, measured at M2); cross-instance staleness of seconds-to-minutes is acceptable for "a dog registered a moment ago."

## Reasoning

At pilot scale, exact brute-force search over an in-memory matrix is optimal on every axis that matters (accuracy: exact; cost: zero; ops: none). The only real design question is *where truth lives*, and the answer that eliminates an entire class of sync bugs is: the database we already operate.

## Consequences & long-term implications

Re-embedding = write new vectors + bounce the service; `embeddingModelId` guards against mixed-model comparisons; `/healthz` exposes `indexSize` for sanity checks. Scale path is staged: GCS snapshot (Option B) → ANN index types → dedicated vector store, each its own ADR when a trigger fires.

## Reversibility

**Easily reversible.** Vectors are portable rows. Trigger to revisit: startup rebuild > ~15 s, corpus > ~100k vectors, or multi-instance staleness causing user-visible misses.

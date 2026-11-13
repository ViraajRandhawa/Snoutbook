# Architecture Overview

> **Purpose:** The system-level map of Snoutbook — components, responsibilities, data flows, and environments — and the entry point to all deeper architecture docs.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Frontend](frontend.md) · [Backend](backend.md) · [AI Overview](../03-ai/overview.md) · [Data Model](data-model.md) · [API Spec](api-spec.md)

This document shows **system context only**. Component internals live in their own docs; all AI internals live in [03-ai/](../03-ai/overview.md). The *why* behind every structural choice is in the [ADRs](decisions/README.md).

## System context

```
┌─────────────────────────┐
│      Flutter app        │  iOS-first (dev/test); camera, registration wizard,
│        (app/)           │  scan UX, profiles          → frontend.md
└───────┬─────────┬───────┘
        │         │
        │ Firebase SDKs                 HTTPS + Firebase ID token
        │ (Auth, Firestore, Storage)    (multipart images / JSON)
        ▼         │                            │
┌─────────────────▼───────┐          ┌─────────▼───────────────┐
│        Firebase         │          │   AI service (FastAPI)  │
│  Auth · Firestore ·     │◄─────────│      (ai-service/)      │
│  Cloud Storage          │  Admin   │  detect · breed · embed │
│        → backend.md     │  SDK     │  · FAISS search         │
└─────────────────────────┘          │       → ../03-ai/       │
                                     │  Cloud Run (container)  │
                                     └─────────────────────────┘
```

Three components, three responsibilities:

| Component | Owns | Never does |
|---|---|---|
| **Flutter app** | All UX; image capture & client-side compression; direct Firebase reads/writes for profiles | AI inference; trust decisions about matches (renders bands the service returns) |
| **Firebase** | Identity (Auth); canonical data (Firestore); binary assets (Storage); access control (security rules) | Business logic (no Cloud Functions in V1 — [ADR-0004](decisions/ADR-0004-firebase-backend.md)) |
| **AI service** | The identification pipeline; embedding index; writing embeddings back to Firestore | Owning user data; serving product content (breed knowledge lives in Firestore) |

The app↔AI-service contract is owned entirely by the [API Specification](api-spec.md). The AI service is deliberately replaceable: the app knows only that contract, so models, index technology, and hosting can evolve independently ([ADR-0005](decisions/ADR-0005-standalone-ai-service.md)).

## The two data flows that matter

**Registration (write path):**

```
app: capture → compress → upload photos to Storage → create dog + photo docs in Firestore
   → POST /v1/dogs/{dogId}/photos/{photoId}/index  (per body/face photo)
ai-service: fetch from Storage → detect+crop → embed → write embedding to the photo doc
          → add vector to in-memory FAISS index
```

**Scan (read path):**

```
app: capture → compress → POST /v1/analyze (multipart image)
ai-service: detect+quality gate → breed estimate → embed → FAISS search
          → soft re-rank (breed, coarse location) → confidence band
app: render band UX → on match/confirm, read dog profile from Firestore
   → record scan document in Firestore
```

Design consequences worth knowing before reading deeper:

- **Firestore is canonical for everything, including embeddings.** The FAISS index is a disposable in-memory acceleration structure rebuilt from Firestore at service start ([ADR-0007](decisions/ADR-0007-faiss-firestore-canonical.md)).
- **The scan photo travels to the service directly** (multipart) rather than via Storage — one hop, lower latency; the app persists it to Storage afterward for the scan record.
- **Trust boundary:** the app authenticates to the service with the user's Firebase ID token; the service verifies it and uses the Admin SDK (bypassing security rules) for its own writes. Details in [Security](security.md).

## Environments

| Environment | Firebase project | AI service | Purpose |
|---|---|---|---|
| **dev** | `pawid-app-dev2` | local (`uvicorn`) or dev Cloud Run | Daily development; safe to wipe |
| **prod** | `pawid-app-prod2` | Cloud Run (`asia-south1`, Mumbai) | Pilot users; treat data as real from M3 on |

Two projects, not one with prefixes — hard isolation for data, rules, and quotas. Wiring and secrets: [Environments & Secrets](../04-engineering/environments-and-secrets.md); deploy paths: [Deployment](../06-operations/deployment.md).

## External dependencies

The full list with failure impact lives in the [Dependency Map](../08-reference/dependency-map.md). The load-bearing three: Firebase (identity+data), Cloud Run (inference hosting), pretrained model weights (Hugging Face / torchvision at build time, baked into the container image).

## Reading order for the rest of the architecture

1. [Data Model](data-model.md) — the nouns
2. [API Specification](api-spec.md) — the app↔AI contract
3. [Frontend](frontend.md) / [Backend](backend.md) — component internals
4. [AI Overview](../03-ai/overview.md) → [Identification Pipeline](../03-ai/identification-pipeline.md) — the verbs
5. [Security](security.md) — who may do what
6. [ADR Index](decisions/README.md) — why all of it is this way

# Snoutbook

**Give every dog a name.**

Snoutbook is a mobile application that gives dogs — especially India's community dogs — a persistent digital identity. Anyone can register a dog with photos and a nose print. Later, anyone else can scan that dog and be introduced to it.

```
See Dog  →  Scan Dog  →  Meet Dog
```

Instead of "a random stray dog," people experience "Meet Bruno."

## What Version 1 does

- Create an account
- Register a dog: photos, nose print, name, basic details
- Scan a dog and identify it if it was registered before
- View the dog's profile, estimated breed, and safe-interaction advice

Version 1 is deliberately **not** a social network. It is identity, recognition, and discovery only. See [Scope](docs/01-product/scope-v1.md).

## Tech stack

| Layer | Technology |
|---|---|
| Mobile app | Flutter (`app/`) |
| Backend | Firebase — Auth, Firestore, Cloud Storage |
| AI service | Python, FastAPI, PyTorch, FAISS (`ai-service/`) |

## Project status

**Pre-M0.** The Development Operating System (this documentation) is established; application code has not started. Current state is always in the [Progress Dashboard](docs/07-tracking/dashboard.md).

## Repository map

```
app/          Flutter mobile application (created in milestone M0)
ai-service/   Python FastAPI AI service (created in milestone M0)
tools/        Development scripts (empty by design in V1)
docs/         The Development Operating System — single source of truth
```

## Start here

- **Full documentation map:** [docs/INDEX.md](docs/INDEX.md)
- **What is this product?** [Vision](docs/01-product/vision.md)
- **Where are we right now?** [Dashboard](docs/07-tracking/dashboard.md)
- **Setting up a dev machine:** [Onboarding](docs/04-engineering/onboarding.md)
- **How development sessions work:** [Session Workflow](docs/00-meta/session-workflow.md)

## The rule that governs this repository

> Nothing important exists outside the documentation. Every session starts by reading it and ends by updating it.

See [Documentation Architecture](docs/00-meta/documentation-architecture.md) for how the knowledge system works.

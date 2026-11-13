# Glossary

> **Purpose:** Defines every domain and project term used across the documentation, so no reader ever guesses.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Documentation Standards](documentation-standards.md) · [Identification Pipeline](../03-ai/identification-pipeline.md)

Add a term the first time any document would otherwise need to explain it inline. Keep definitions to 1–3 sentences; link to the canonical document for depth.

## Product terms

| Term | Definition |
|---|---|
| **Community dog** | A free-roaming dog living in a neighborhood without a single owner, often cared for informally by residents. The primary subject of Snoutbook in India. |
| **Indie / Pariah dog** | The Indian native landrace dog (Indian Pariah Dog) and its street mixes. Treated as a first-class "breed" in Snoutbook, not an "unknown." |
| **Ear notch** | A small, deliberate cut in a street dog's ear made under India's Animal Birth Control (ABC) programs to mark the dog as sterilized and (usually) rabies-vaccinated. Captured as a profile field. |
| **Registration** | Creating a dog's identity: photos + nose print + basic details. See [F-003](../05-planning/features/F-003-dog-registration.md). |
| **Scan** | Pointing the camera at a dog to identify it. The core loop: *See Dog → Scan Dog → Meet Dog*. |
| **Match** | A scan result where the system is confident the photographed dog equals a registered dog. |
| **Candidate** | A registered dog returned by vector search as a possible match, before confidence policy is applied. |
| **"Meet Bruno" moment** | The M3 validation demo: register a dog on phone A, scan it on phone B, its profile appears. The product's reason to exist. |
| **Interaction advice** | Safety-first guidance shown on a profile about how (and whether) to approach a dog. Always conservative; see [Breed Knowledge Base](../03-ai/breed-knowledge-base.md). |
| **Nose print** | Close-up photo(s) of a dog's nose. Dog nose patterns are individually unique; in V1 they are **captured and stored but not used for matching** (see [ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md)). |

## AI terms

| Term | Definition |
|---|---|
| **Detection** | Locating the dog in a photo (bounding box) and confirming a dog is present. First pipeline stage. |
| **Embedding / descriptor** | A fixed-length vector representing a dog photo's visual identity; similar dogs → nearby vectors. See [Embedding & Search](../03-ai/embedding-and-search.md). |
| **Vector search** | Finding the nearest stored embeddings to a query embedding. Implemented with FAISS. |
| **FAISS** | Facebook AI Similarity Search — the in-process library used for vector search. |
| **Cosine similarity** | Similarity measure between L2-normalized embeddings; 1.0 = identical direction. Our match score. |
| **Confidence band** | Policy mapping of best-match score to UX outcome: `high` → show profile, `mid` → "is it one of these?", `low` → offer registration. See [ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md). |
| **Margin** | Score gap between the best and second-best candidate dog; low margin demotes `high` to `mid`. |
| **Soft signal** | A factor (breed estimate, coarse location) that re-ranks candidates but never excludes them. See [ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md). |
| **Breed estimate** | Top-k breed labels with confidences. An estimate for display and ranking, never an identity claim. |
| **Re-identification (re-ID)** | Recognizing a specific individual (this dog), as opposed to classification (a dog / this breed). Snoutbook's core CV problem. |
| **Backbone** | The pretrained neural network producing embeddings or classifications. Tracked in the [Model Registry](../03-ai/model-registry.md). |
| **Quality gate** | Pipeline step rejecting unusable photos (no dog, too small, too blurry) before matching. |

## Development OS terms

| Term | Definition |
|---|---|
| **Development OS (Dev OS)** | This documentation system: the project's single source of truth, loaded at session start, updated at session end. |
| **ADR** | Architecture Decision Record — immutable record of a significant decision and its reasoning. In `02-architecture/decisions/`. |
| **Registry** | A single Markdown file holding many small ID'd rows (bugs, risks, questions, debt). |
| **Derived document** | Pointer/status view maintained by protocol (INDEX, dashboard, sub-indexes); never holds canonical content. |
| **Session** | One continuous block of development work; produces exactly one devlog entry. |
| **Devlog** | Append-only, per-session engineering journal in `07-tracking/devlog/`. |
| **Placement table** | The "where does X go?" table in [Documentation Architecture](documentation-architecture.md#6-placement-table--where-does-x-go). |
| **Exit criteria** | Observable conditions that must be true for a milestone to be Done. |
| **Definition of Done (DoD)** | Per-feature checklist (code + tests + docs + demo) that must pass before the feature is marked Done. |

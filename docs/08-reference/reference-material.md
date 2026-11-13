# Reference Material

> **Purpose:** Curated pointers to external knowledge — papers, datasets, platform docs, and domain sources — with a note on why each matters to Snoutbook.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Model Registry](../03-ai/model-registry.md) · [AI Roadmap](../03-ai/ai-roadmap.md) · [Breed Knowledge Base](../03-ai/breed-knowledge-base.md)

Add anything you had to search for twice. Every entry needs a "why it matters" — links without context rot into noise. Verify claims against current versions before relying on them; entries record why we *saved* them, not eternal truth.

## Animal re-identification (the core problem)

| Resource | Why it matters |
|---|---|
| **WildlifeDatasets / MegaDescriptor** (GitHub: `WildlifeDatasets/wildlife-datasets`; models on HF) | The primary embedder hypothesis (`megadesc-t-v1`): foundation models trained specifically for individual animal re-ID + the largest curated collection of re-ID datasets |
| **DINOv2** (Meta AI, 2023) | Self-supervised ViT features; the fallback embedder — strong fine-grained instance discrimination without fine-tuning |
| **DogFaceNet** (Mougeot et al., 2019) | Prior art on dog *facial* re-ID (triplet loss); informs why face-only approaches are brittle for street capture angles |
| **Animal re-ID survey literature** (search: "animal re-identification deep learning survey") | Map of methods (global descriptor vs. part-based vs. metric learning) for the Horizon-1 fine-tuning work |
| **Amur tiger / elephant / whale re-ID challenges** (Kaggle, LILA BC) | Evaluation-protocol patterns (per-individual splits, leave-one-out) our [field-v1 protocol](../04-engineering/testing-strategy.md#ai-evaluation) borrows |

## Nose-print identification (research track, [ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md))

| Resource | Why it matters |
|---|---|
| Dog nose-print uniqueness studies (veterinary literature; Japanese & Korean biometric papers, e.g. "dog nose pattern recognition") | Establishes biological uniqueness + stability from ~6 months — the premise behind capture-now |
| **Petnow** (commercial nose-print ID app) | Existence proof that phone-camera nose biometrics can work; study their capture UX constraints (guided macro, quality gating) |
| SIFT/ORB classical keypoint matching literature | The cheap first baseline for the nose research track before any training |

## Dog breed datasets & classifiers

| Resource | Why it matters |
|---|---|
| **Stanford Dogs** (120 classes, ~20k images) | The de-facto label space our classifier candidates are trained on; also the source of [the Indie problem](../03-ai/breed-classification.md#the-indie-problem) — no Pariah class |
| **Tsinghua Dogs** (130 classes) | Larger alternative; same Western-purebred skew |
| ImageNet-1k dog classes (~120) | Zero-dependency classifier fallback (`breed-imagenet-dogclasses-v1`) |
| **INDog / Indian street dog images** (open datasets are sparse — collect our own) | Confirms the gap: Indie-labeled data barely exists publicly; our field set + pilot photos are the asset |

## India domain knowledge

| Resource | Why it matters |
|---|---|
| **ABC (Animal Birth Control) Rules, 2023** (Government of India) | Legal/operational context for ear-notching and street-dog management; source for `indiaContext` content |
| WHO / NCDC rabies guidance (wash + PEP protocol) | The exact source behind the mandatory safety line in every breed entry ([Breed KB rule 3](../03-ai/breed-knowledge-base.md#editorial-rules-safety-critical--treat-violations-as-s1-bugs)) |
| Indian animal-welfare orgs (AWBI, local NGOs) | Fact-checking for interaction advice; future NGO-dashboard stakeholders ([Future Ideas](../01-product/future-ideas.md)) |
| Indian Pariah Dog breed references (INDog project) | Canonical source for the flagship `indie` content entry |

## Platform documentation (bookmarks)

FlutterFire (`firebase.flutter.dev`) · Firestore security rules reference + emulator testing guide · Cloud Run (container contract, cold starts, min-instances) · FAISS wiki (`IndexFlatIP`, `IndexIDMap`) · torchvision detection models · timm docs · FastAPI + Pydantic v2 docs · Firebase Admin (Python) token verification · Google Play policies (account deletion, camera-permission declarations — release-checklist inputs).

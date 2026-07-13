# ADR-0015: Versioning — semver for the app, /v1 for the API, registry IDs for models

> **Purpose:** Records how every versioned thing in PawID is numbered, and which version signals what.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Git Workflow](../../04-engineering/git-workflow.md) · [API Spec](../api-spec.md) · [Model Registry](../../03-ai/model-registry.md)

## Decision

Four independent version axes, each with one owner:

| Thing | Scheme | Owner / where recorded |
|---|---|---|
| **App** | Semver `0.MINOR.PATCH` pre-release → `1.0.0` at V1 launch; `pubspec.yaml` `version:` + Android `versionCode` monotonic | [Release Checklist](../../06-operations/release-checklist.md) |
| **Repo milestones** | Git tag `v0.M.0` when milestone M completes (`v0.1.0` = M1 … `v0.5.0` = M5), `v1.0.0` = release | [Git Workflow](../../04-engineering/git-workflow.md) |
| **AI service API** | URL path `/v1`; breaking change ⇒ `/v2` + ADR; additive = allowed | [API Spec](../api-spec.md#conventions) |
| **Models & pipeline** | `modelId` strings (e.g. `megadesc-t-v1`) per artifact + `pipelineVersion` date-tag (e.g. `2026-07-a`) in analyze responses | [Model Registry](../../03-ai/model-registry.md) |

Documents are **not** individually versioned — git history is their versioning ([Documentation Standards](../../00-meta/documentation-standards.md)).

## Context

Four things evolve on four cadences: the app ships to devices (slow, user-visible), the API is a contract (must be stable), models swap freely behind it (fast), and milestones need celebratory/reference points. One number cannot serve four masters.

## Alternatives considered

### Option A — Independent axes (chosen)

- **Pros:** Each consumer reads exactly the signal it needs (a stored embedding cares about `modelId`, not app version); model churn doesn't fake-inflate app versions; API stability is legible in the URL.
- **Cons:** Four small schemes to remember — mitigated by this table being the single reference.

### Option B — One project version stamped on everything (rejected)

- **Pros:** Simple to state.
- **Cons:** Meaningless in practice: bumping the "project" for an embedder swap forces app releases that change nothing, and hides which contract actually moved.

## Trade-offs accepted

Slight bookkeeping (tag on milestone completion, registry row on model change) — both already required by session/milestone protocol.

## Reasoning

Version numbers are communication; independent axes make each number mean one true thing. The `modelId`-on-every-vector rule ([Data Model](../data-model.md#dogsdogidphotosphotoid)) is the safety-critical case: it structurally prevents comparing embeddings across incompatible models.

## Consequences & long-term implications

Milestone reviews gain a tagging step; `pipelineVersion` in responses makes field reports diagnosable ("which pipeline saw this scan?"); store releases follow the checklist's version-bump procedure.

## Reversibility

**Easily reversible** (conventions, not code). Unlikely to need it.

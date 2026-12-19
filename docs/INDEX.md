# Snoutbook Documentation Index

> **Purpose:** The master map of the Development OS — every document, its one-line job, and reading paths by intent.
> **Class:** Derived (updated whenever a file is added/moved; never holds content) · **Status:** Active
> **Up:** [README](../README.md) · **Related:** [Documentation Architecture](00-meta/documentation-architecture.md) (how this system works)

## Reading paths by intent

| You are… | Read, in order |
|---|---|
| **Resuming work (every session)** | [Dashboard](07-tracking/dashboard.md) → [Roadmap](05-planning/roadmap.md) → active milestone → latest [devlog](07-tracking/devlog/README.md) → [Open Questions](07-tracking/open-questions.md) — then [Session Workflow](00-meta/session-workflow.md) |
| **New to the project** | [Vision](01-product/vision.md) → [Scope](01-product/scope-v1.md) → [Architecture Overview](02-architecture/overview.md) → [Onboarding](04-engineering/onboarding.md) |
| **Working on AI** | [AI Overview](03-ai/overview.md) → [Identification Pipeline](03-ai/identification-pipeline.md) → [Model Registry](03-ai/model-registry.md) → relevant ADRs |
| **Reviewing the product** | [Vision](01-product/vision.md) → [Principles](01-product/product-principles.md) → [User Flows](01-product/user-flows.md) → [Screens](01-product/screens.md) → [Goals & Metrics](01-product/goals-and-metrics.md) |
| **Understanding a decision** | [Decision Log](07-tracking/decision-log.md) → the linked [ADR](02-architecture/decisions/README.md) |
| **About to ship** | [Release Checklist](06-operations/release-checklist.md) → [Deployment](06-operations/deployment.md) → [Store Submission](06-operations/store-submission/README.md) |

## 00-meta — the Dev OS itself

| Document | Job |
|---|---|
| [documentation-architecture.md](00-meta/documentation-architecture.md) | How the knowledge system works: principles, lifecycle classes, placement table |
| [documentation-standards.md](00-meta/documentation-standards.md) | How every doc is written: header block, linking, naming, statuses |
| [session-workflow.md](00-meta/session-workflow.md) | Session start/end protocol; weekly review; session types |
| [glossary.md](00-meta/glossary.md) | Every domain and project term |
| [prompt-library.md](00-meta/prompt-library.md) | Copy-paste prompts per session type |
| templates/ — [ADR](00-meta/templates/template-adr.md) · [feature](00-meta/templates/template-feature.md) · [milestone](00-meta/templates/template-milestone.md) · [devlog](00-meta/templates/template-devlog.md) · [bug](00-meta/templates/template-bug.md) | Copy-only sources for every recurring doc type |

## 01-product — what and why

| Document | Job |
|---|---|
| [vision.md](01-product/vision.md) | The problem, the vision, who it's for, the bet |
| [product-principles.md](01-product/product-principles.md) | Eight decision heuristics that settle arguments |
| [goals-and-metrics.md](01-product/goals-and-metrics.md) | V1 goals, validation questions, success numbers |
| [scope-v1.md](01-product/scope-v1.md) | Binding in/out list + boundary rulings + change control |
| [user-flows.md](01-product/user-flows.md) | Every journey: onboarding, register, scan, meet, lists, account |
| [screens.md](01-product/screens.md) | All 14 screens: job, contents, states, navigation |
| [future-ideas.md](01-product/future-ideas.md) | The parking lot (non-binding) + explicitly rejected ideas |

## 02-architecture — how it's built

| Document | Job |
|---|---|
| [overview.md](02-architecture/overview.md) | System context: components, data flows, environments |
| [frontend.md](02-architecture/frontend.md) | Flutter: layers, state management, navigation, folders |
| [backend.md](02-architecture/backend.md) | Firebase: services used, data organization, platform limits |
| [data-model.md](02-architecture/data-model.md) | **Authoritative** schemas: users, dogs, photos, scans, breeds, storage |
| [api-spec.md](02-architecture/api-spec.md) | **Authoritative** app↔AI contract: endpoints, errors, versioning |
| [security.md](02-architecture/security.md) | AuthN/Z, rules, trust boundary, privacy commitments, deletion |
| [decisions/README.md](02-architecture/decisions/README.md) | ADR index — **21 ADRs**, the *why* behind everything above |

## 03-ai — the intelligence

| Document | Job |
|---|---|
| [overview.md](03-ai/overview.md) | AI component map; the four separated concerns; V1/not-V1 line |
| [identification-pipeline.md](03-ai/identification-pipeline.md) | **Authoritative** stage-by-stage pipeline spec with contracts |
| [breed-classification.md](03-ai/breed-classification.md) | Classifier + the Indie problem + label mapping |
| [embedding-and-search.md](03-ai/embedding-and-search.md) | Embedder requirements, bake-off, FAISS lifecycle, model swaps |
| [confidence-and-matching.md](03-ai/confidence-and-matching.md) | Re-ranking formula, band policy, calibration procedure |
| [breed-knowledge-base.md](03-ai/breed-knowledge-base.md) | Curated content: schema, safety-critical editorial rules, coverage |
| [model-registry.md](03-ai/model-registry.md) | Every model artifact: identity, license, measured numbers |
| [ai-roadmap.md](03-ai/ai-roadmap.md) | Everything deferred: horizons, research tracks, triggers, dataset strategy |

## 04-engineering — how we work

| Document | Job |
|---|---|
| [repository-structure.md](04-engineering/repository-structure.md) | Monorepo layout + component isolation rules |
| [coding-standards.md](04-engineering/coding-standards.md) | Dart + Python standards, tool-enforced |
| [git-workflow.md](04-engineering/git-workflow.md) | Branching, conventional commits, tags, issue-tracking strategy |
| [testing-strategy.md](04-engineering/testing-strategy.md) | Test pyramid per component, AC→test mapping, AI evaluation protocol |
| [environments-and-secrets.md](04-engineering/environments-and-secrets.md) | dev/prod split, config inventory, secrets rules |
| [errors-and-logging.md](04-engineering/errors-and-logging.md) | Error taxonomy, failure UX rules, structured logging |
| [dependencies.md](04-engineering/dependencies.md) | Dependency policy, license rules (AGPL ban), rationale table |
| [onboarding.md](04-engineering/onboarding.md) | Blank Windows machine → productive session |

## 05-planning — what, when

| Document | Job |
|---|---|
| [README.md](05-planning/README.md) | The planning system: hierarchy, statuses, estimation, cadence |
| [roadmap.md](05-planning/roadmap.md) | M0→M5 sequence + current position + sequencing logic |
| milestones/ — [M0](05-planning/milestones/M0-foundation.md) · [M1](05-planning/milestones/M1-registration.md) · [M2](05-planning/milestones/M2-ai-core.md) · [M3](05-planning/milestones/M3-scan-and-identify.md) · [M4](05-planning/milestones/M4-knowledge-and-history.md) · [M5](05-planning/milestones/M5-hardening-and-beta.md) | Each: goal, phases, features, exit criteria |
| [features/README.md](05-planning/features/README.md) | Feature index — **F-001…F-016** with milestone/priority/status |

## 06-operations — shipping and running

| Document | Job |
|---|---|
| [deployment.md](06-operations/deployment.md) | Ship paths per component + rollback |
| [release-checklist.md](06-operations/release-checklist.md) | The V1 gate, executed into a devlog entry |
| [store-submission/](06-operations/store-submission/README.md) | The submission pack: [Play runbook](06-operations/store-submission/play-store-runbook.md), [iOS runbook](06-operations/store-submission/app-store-runbook.md), [App Store 1.0 sheet](06-operations/store-submission/app-store-1.0.md), [TestFlight CI](06-operations/store-submission/testflight-ci.md), [owner tasks](06-operations/store-submission/owner-tasks.md), [Supabase legal drafts](06-operations/store-submission/supabase-legal-drafts.md), [prod setup](06-operations/store-submission/prod-setup.md), [public site](06-operations/store-submission/site/README.md), listing copy, privacy policy, console declarations, signing |
| [beta-testing.md](06-operations/beta-testing.md) | Tester-facing guide: install, what to test, what's real vs. demo, reporting |
| [full-test-pass.md](06-operations/full-test-pass.md) | Owner's full manual test pass on real phones, A–L, with the bug report format |
| [supabase-cutover.md](06-operations/supabase-cutover.md) | The move to Supabase: dry run, the window, rollback (ADR-0049) |
| [costs.md](06-operations/costs.md) | Cost model, budget ($15/mo), alarms, cost smells |

## 07-tracking — the living state

| Document | Job |
|---|---|
| [dashboard.md](07-tracking/dashboard.md) | **Read first every session:** state, blockers, next 3 actions |
| [decision-log.md](07-tracking/decision-log.md) | Chronological one-liners of every decision |
| [tech-debt.md](07-tracking/tech-debt.md) | TD-### registry with repay plans |
| [known-limitations.md](07-tracking/known-limitations.md) | Accepted shortcomings + their honest mitigations |
| [bugs.md](07-tracking/bugs.md) | BUG-### registry |
| [open-questions.md](07-tracking/open-questions.md) | Q-### registry with needed-by milestones |
| [risks.md](07-tracking/risks.md) | R-### register with triggers |
| [devlog/README.md](07-tracking/devlog/README.md) | Session history index (entries are permanent) |

## 08-reference — external knowledge

| Document | Job |
|---|---|
| [reference-material.md](08-reference/reference-material.md) | Papers, datasets, platform docs, India domain sources — with why-it-matters |
| [dependency-map.md](08-reference/dependency-map.md) | Everything external: failure impact + exit costs |

---

**Maintaining this index:** add a row when adding a file (session-end step 8); this file lists *jobs*, never status (status lives in the [dashboard](07-tracking/dashboard.md)) and never content (content lives in the documents).

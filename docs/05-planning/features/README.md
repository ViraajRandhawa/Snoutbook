# Feature Index

> **Purpose:** Pointer index of all V1 features — ID, milestone, priority, status; specs live in the feature docs.
> **Class:** Derived · **Status:** Active
> **Up:** [Index](../../INDEX.md) · **Related:** [Planning System](../README.md) · [Roadmap](../roadmap.md) · [Feature template](../../00-meta/templates/template-feature.md)

Status column is updated by the session-end protocol; detailed progress (task checkboxes) lives inside each feature. New features: copy the [template](../../00-meta/templates/template-feature.md), take the next ID, add a row here and to the owning milestone.

| ID | Feature | Milestone | Type | Priority | Status |
|---|---|---|---|---|---|
| [F-001](F-001-project-scaffolding.md) | Project scaffolding | [M0](../milestones/M0-foundation.md) | technical | P1 | **Done** (2026-07-17; prod flavors deferred → TD-BETA-FLAVORS) |
| [F-002](F-002-accounts-and-auth.md) | Accounts & authentication | [M1](../milestones/M1-registration.md) | product | P1 | Active (code done 2026-07-17; console + device ACs remain) |
| [F-003](F-003-dog-registration.md) | Dog registration flow | [M1](../milestones/M1-registration.md) | product | P1 | Active (wizard done 2026-07-17; real-dog registrations remain) |
| [F-004](F-004-photo-capture-upload.md) | Photo capture & upload pipeline | [M1](../milestones/M1-registration.md) | technical | P1 | Active (pipeline + privacy test done 2026-07-17; Storage upload → TD-BETA-PHOTO) |
| [F-005](F-005-nose-print-capture.md) | Nose print capture | [M1](../milestones/M1-registration.md) | product | P1 | Active (capture/skip/nudge done 2026-07-17; field test T5 remains) |
| [F-006](F-006-dog-profile.md) | Dog profile screen | [M1](../milestones/M1-registration.md) | product | P1 | Active (code done 2026-07-17; device check remains) |
| [F-007](F-007-ai-service-foundation.md) | AI service foundation & deployment | [M2](../milestones/M2-ai-core.md) | technical | P1 | Active (shell code-complete; deploy remains) |
| [F-008](F-008-dog-detection.md) | Dog detection & quality gate | [M2](../milestones/M2-ai-core.md) | technical | P1 | Planned |
| [F-009](F-009-breed-classification.md) | Breed classification | [M2](../milestones/M2-ai-core.md) | technical | P2 | Planned |
| [F-010](F-010-embedding-and-search.md) | Visual embedding & vector search | [M2](../milestones/M2-ai-core.md) | technical | P1 | Planned |
| [F-011](F-011-scan-and-identify.md) | Scan & identify (end-to-end) | [M3](../milestones/M3-scan-and-identify.md) | product | P1 | Planned |
| [F-012](F-012-breed-knowledge.md) | Breed knowledge & interaction advice | [M4](../milestones/M4-knowledge-and-history.md) | product | P1 | Planned |
| [F-013](F-013-my-dogs-and-history.md) | My Dogs & scan history | [M4](../milestones/M4-knowledge-and-history.md) | product | P2 | Planned |
| [F-014](F-014-account-management.md) | Account management & deletion | [M5](../milestones/M5-hardening-and-beta.md) | product | P1 | Planned |
| [F-015](F-015-paw-pack-chats.md) | Paw Pack Chats (breed chat rooms) | [M1](../milestones/M1-registration.md) | product | P1 | Superseded by F-016 (2026-11-13, [ADR-0021](../../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md)) |
| [F-016](F-016-dog-comments.md) | Comments on dog profiles; report a dog | [M1](../milestones/M1-registration.md) | product | P1 | Active (built on PR #8; not deployed) |

Next available ID: **F-017**.

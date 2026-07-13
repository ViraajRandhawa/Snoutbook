# Technical Debt

> **Purpose:** Registry of deliberate shortcuts — what we owe, the interest it charges, and when we plan to repay.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Known Limitations](known-limitations.md) · [Session Workflow](../00-meta/session-workflow.md)

Debt = *we chose the quicker path and know the better one* (distinct from [known limitations](known-limitations.md) = accepted product shortcomings not slated for fixing). Rows are created in the same session the shortcut is taken — silent debt is the only unacceptable kind. Severity: `S1` actively hurting · `S2` charging interest · `S3` cheap to carry. Statuses: `Open`, `Repaid (link)`, `Accepted (reason — reclassified to limitation)`.

| ID | Debt | Why taken | Interest it charges | Repay plan | Sev | Status |
|---|---|---|---|---|---|---|
| **TD-001** | No CI — quality gates run manually via session protocol | Zero infra before there's code to gate | Human-discipline dependency; a skipped gate ships a red state | Stand up GitHub Actions (analyze + tests, path-filtered) during **M2** ([M2 milestone-level work](../05-planning/milestones/M2-ai-core.md#milestone-level-work)) | S2 | Open |
| **TD-002** | No crash reporting in the app | One less SDK/consent surface during build phase | Field crashes invisible except via user reports | Decide Crashlytics adopt-or-defer at **M5** (checklist forces closure) | S3 | Open |
| **TD-003** | Confidence thresholds are uncalibrated placeholders (0.80/0.60/0.05) | Can't calibrate without field data; values needed for development | Any pre-M3 accuracy impression is noise; must not demo as if real | **M3 calibration procedure** ([Confidence & Matching](../03-ai/confidence-and-matching.md#calibration-procedure-m3-task-repeat-after-any-embedder-change)) retires this | S2 | Open |
| **TD-004** | Index rebuild-on-boot reads every embedding from Firestore | Simplest correct design at pilot scale ([ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md) — deliberate) | Cold starts slow linearly with corpus; Firestore reads per boot | None scheduled — **trigger owned by ADR-0007** (> 15 s rebuild or > ~100k vectors → GCS snapshot ADR) | S3 | Open |
| **TD-005** | No app integration tests until M3 | Widget + unit coverage sufficient while flows are single-screen | Cross-screen regressions (wizard, scan handoffs) caught only manually | F-011-T9 introduces `integration_test` for the two state-machine flows at **M3** | S3 | Open |
| **TD-006** | Deletion sequence is client-driven (multi-step, interruptible) | No Cloud Functions in V1 ([ADR-0004](../02-architecture/decisions/ADR-0004-firebase-backend.md)) | Rare partial-deletion states possible; manual sweep burden | Escalate to server-side path **only if** pilot shows real orphan rates ([F-014 risk note](../05-planning/features/F-014-account-management.md#risks--mitigations)) | S3 | Open |

## Repaid

| ID | Debt | Repaid by |
|---|---|---|
| *(none yet)* | | |

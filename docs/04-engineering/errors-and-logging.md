# Errors & Logging

> **Purpose:** Defines the error taxonomy, handling patterns, user-facing error rules, and logging standards for both components.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Coding Standards](coding-standards.md) · [API Spec](../02-architecture/api-spec.md) · [Screens](../01-product/screens.md)

Principle: **every failure has a designed experience.** An unhandled exception reaching a user is a bug regardless of rarity; a swallowed exception is worse. Wire-level error codes are owned by the [API Spec](../02-architecture/api-spec.md#error-envelope-all-non-2xx) — this document owns everything around them.

## App error taxonomy (Dart)

One sealed hierarchy in `core/`; every repository maps SDK/HTTP failures into it — UI code never sees a `FirebaseException` or raw status code:

| AppError | Sources mapped in | UX rule |
|---|---|---|
| `NoConnection` | socket/timeouts, Firestore unavailable | inline retry affordance; never a dialog wall |
| `NotSignedIn` | auth state loss, 401 from service | route to sign-in, preserve intent where cheap |
| `PermissionDenied` | rules denials | "You can't edit this dog" — honest, no retry |
| `ScanRejected(reason)` | 422 `NO_DOG_DETECTED` / `LOW_QUALITY` | reason-specific retake tips ([S-06 REJECTED](../01-product/screens.md#s-06--scan-result)) |
| `ServiceWarmingUp` | 503 `WARMING_UP` | patient copy + auto-retry ≤ 30 s |
| `RateLimited` | 429 | back-off copy |
| `Unexpected(detail)` | everything else | generic apology + retry; detail logged, never shown |

**User-facing copy rules:** plain words, no codes/jargon; say what the user can *do*; never blame ("invalid input"); the humble voice extends to failure ("We couldn't find a dog in this photo — get a bit closer?").

## App logging

`dart:developer` log wrapper in `core/` with levels `debug|info|warn|error`. `debug` compiled out of prod flavor. **Never log:** tokens, emails, image bytes, precise locations. Crash reporting (Crashlytics) is deliberately deferred to M5 decision (TD-002) — pilot-scale failures are debugged from service logs + user reports.

## AI service errors (Python)

Typed exceptions from pipeline/search code (`NoDogDetected`, `LowQuality(reason)`, `NotFound`, …) → one FastAPI exception-handler layer → the [error envelope](../02-architecture/api-spec.md#error-envelope-all-non-2xx). Rules: no bare `except`; catch-all handler returns `INTERNAL` with a request id and logs the traceback; **inputs are never trusted** — validation failures are 4xx, not 500s.

## AI service logging

Structured JSON to stdout (Cloud Run → Cloud Logging automatically):

```json
{ "severity": "INFO", "requestId": "…", "route": "/v1/analyze", "uid": "…",
  "elapsedMs": 2140, "stages": { "detect": 380, "embed": 900, "search": 12, "rank": 3 },
  "gate": "pass", "band": "high", "topScore": 0.87, "margin": 0.09,
  "pipelineVersion": "2026-07-a" }
```

- One summary line per request (the calibration dataset in disguise — [Confidence & Matching](../03-ai/confidence-and-matching.md#calibration-procedure-m3-task-repeat-after-any-embedder-change) consumes these), plus startup lines (model load ms, index rebuild ms/size — the [ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md) trigger metric).
- `uid` is logged (needed for rate-limit forensics), image content never; `severity=ERROR` always carries `requestId` + traceback.
- Retention: Cloud Logging defaults (30 d) suffice for V1.

## Patterns (normative)

1. **Fail closed on writes, soft on reads:** a failed profile read shows a retry state; a failed registration upload rolls the wizard back with nothing partial made public ([Flow B](../01-product/user-flows.md#flow-b--register-a-dog-deliberate)).
2. **Retries:** app retries idempotent GETs and `WARMING_UP` automatically (bounded, jittered); never auto-retries non-idempotent writes — the user re-triggers.
3. **Timeouts everywhere:** app→service 30 s hard; service→Storage/Firestore per-call timeouts; nothing waits forever.
4. **Degradation ladder in the pipeline:** breed failure → omit breed, continue ([pipeline failure table](../03-ai/identification-pipeline.md#failure--edge-behavior-normative)); embedding/search failure → honest `INTERNAL`, never a fake `low` band (a wrong "unknown dog" quietly creates duplicates — worse than an error).

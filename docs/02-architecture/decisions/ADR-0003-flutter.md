# ADR-0003: Flutter for the mobile app

> **Purpose:** Records the decision to build the mobile app with Flutter, and why it beats the alternatives for PawID's constraints.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Frontend Architecture](../frontend.md) · [Scope V1](../../01-product/scope-v1.md)

## Decision

The mobile app is built with Flutter, single codebase for Android and iOS. Android is the V1 release target; iOS builds are produced on a Mac when needed.

## Context

Solo developer on **Windows**; product needs first-class camera UX (scan + macro nose-print capture), Firebase integration, and eventually both stores. This direction was set at project inception; this ADR records the reasoning so it isn't folklore.

## Alternatives considered

### Option A — Flutter (chosen)

- **Pros:** One codebase; excellent Windows dev experience with Android; first-party Firebase plugins (FlutterFire); mature `camera` plugin; fast iteration (hot reload); consistent UI without per-platform work.
- **Cons:** Dart is a project-specific skill; iOS release still requires a Mac (true of every option); large-ish binaries; occasional plugin-quality roulette.

### Option B — Native Android (Kotlin), iOS later (rejected)

- **Pros:** Best camera control (CameraX), smallest runtime risk, platform-perfect UX.
- **Cons:** iOS becomes a rewrite, not a build; slower solo iteration; Firebase parity fine but two codebases forever.

### Option C — React Native / Expo (rejected)

- **Pros:** Huge ecosystem, JS familiarity, OTA updates.
- **Cons:** Camera + image-processing path (native modules, new-architecture churn) is historically the weak spot — and camera *is* our product; Firebase via community modules; more native-glue debugging for a solo dev on Windows.

## Trade-offs accepted

We accept Dart's smaller talent pool and Mac-gated iOS releases in exchange for one codebase iterated quickly from Windows.

## Reasoning

The product is a camera loop wrapped in ~11 screens. Flutter's camera + Firebase story is proven, and cross-platform-from-one-codebase preserves the iOS option without paying for it now ([Principle 7](../../01-product/product-principles.md#7-validation-over-perfection)).

## Consequences & long-term implications

Team-of-one owns Dart + Python; state management and structure standardized in [Frontend Architecture](../frontend.md); nose-print macro capture quality on varied Android cameras becomes a tracked risk ([risks](../../07-tracking/risks.md)).

## Reversibility

**Effectively irreversible** (a rewrite). Framework risk is mitigated by Flutter's maturity and Google backing; the AI service and backend are framework-agnostic regardless.

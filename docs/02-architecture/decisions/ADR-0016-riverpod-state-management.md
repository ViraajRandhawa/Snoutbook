# ADR-0016: Flutter state management — Riverpod

> **Purpose:** Records the (proposed) choice of Riverpod as the app's state management and dependency injection layer.
> **Class:** Permanent · **Status:** **Proposed** — confirm or reject during M0 (F-001); tracked as [Q-001](../../07-tracking/open-questions.md)
> **Up:** [ADR Index](README.md) · **Related:** [Frontend Architecture](../frontend.md) · [Testing Strategy](../../04-engineering/testing-strategy.md)

*This ADR is deliberately left Proposed: it should be confirmed against real code during M0 scaffolding, demonstrating the ADR lifecycle. Acceptance criteria for confirming it are at the bottom.*

## Decision (proposed)

Riverpod (`flutter_riverpod`, code-gen variant optional) provides state management and dependency injection: repository providers at the data layer, `AsyncNotifier`s per feature flow, `AsyncValue` rendering in widgets ([Frontend Architecture](../frontend.md#state-management)).

## Context

Eleven screens, three of which are stateful flows (scan state machine, registration wizard draft, auth gate). Needs: testability without Firebase (fake repositories), compile-time safety, async-first ergonomics, and a pattern one developer can apply uniformly without ceremony.

## Alternatives considered

### Option A — Riverpod (proposed)

- **Pros:** DI + state in one system (no separate locator); provider overrides make widget tests trivially Firebase-free; `AsyncValue` forces loading/error handling (mandated by [Screens](../../01-product/screens.md)); compile-safe, no `BuildContext` coupling; scales down to simple screens without boilerplate.
- **Cons:** Magic-feeling API for newcomers; two API generations (manual vs code-gen) create doc confusion; discipline needed to keep logic in notifiers, not providers-everywhere spaghetti.

### Option B — BLoC (rejected pending M0)

- **Pros:** Strongest conventions; event-sourced state is great for complex flows; huge docs ecosystem.
- **Cons:** Ceremony (events + states + blocs per feature) heavy for a ~11-screen app; still needs separate DI (get_it/provider); the scan flow fits a single `AsyncNotifier` better than an event bus.

### Option C — Vanilla `ChangeNotifier` + `provider` (rejected)

- **Pros:** Minimal concepts, Flutter-team blessed baseline.
- **Cons:** Manual disposal/async plumbing exactly where our risk is (async flows); weaker test-override story; tends to accrete ad-hoc patterns — the thing standards exist to prevent.

## Trade-offs accepted

We adopt Riverpod's learning curve and its ecosystem churn (v2 → v3 API evolution) in exchange for the best test-seam story per line of code.

## Reasoning

The decisive requirement is cheap fakes at the repository boundary ([Testing Strategy](../../04-engineering/testing-strategy.md) builds on it). Riverpod makes the test seam the *default* wiring, not an extra layer.

## Consequences & long-term implications

`core/` exposes provider wiring conventions; all feature controllers follow one shape; if M0 disconfirms (see below), BLoC is the fallback and this ADR flips to Rejected with a successor.

## Reversibility

**Reversible with effort** while the app is small (M0–M1); effectively locked once ~5 features build on it — hence deciding now-ish.

## Confirmation criteria (to flip Proposed → Accepted at M0)

- [ ] Auth gate + one async flow (fake scan) built cleanly with providers + `AsyncNotifier`
- [ ] Widget test overriding a repository provider with a fake passes without Firebase
- [ ] No blocker found in `camera` plugin interop

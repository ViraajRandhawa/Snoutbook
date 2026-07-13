# ADR-0016: Flutter state management — Riverpod

> **Purpose:** Records the (proposed) choice of Riverpod as the app's state management and dependency injection layer.
> **Class:** Permanent · **Status:** **Accepted** — confirmed at M0 (F001-T3, 2026-07-13); [Q-001](../../07-tracking/open-questions.md) closed
> **Up:** [ADR Index](README.md) · **Related:** [Frontend Architecture](../frontend.md) · [Testing Strategy](../../04-engineering/testing-strategy.md)

*This ADR was deliberately left Proposed to be confirmed against real code during M0 scaffolding, demonstrating the ADR lifecycle. It was confirmed at F001-T3 (2026-07-13) — see the confirmation outcome at the bottom.*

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

- [x] Auth gate + one async flow (fake scan) built cleanly with providers + `AsyncNotifier`
- [x] Widget test overriding a repository provider with a fake passes without Firebase
- [x] No blocker found in `camera` plugin interop

**Confirmation outcome (F001-T3, 2026-07-13 — session 003):** Confirmed. The auth gate is a single `go_router` redirect driven by an `AsyncNotifier` (`AuthController`) over an `AuthRepository` abstraction; three widget tests exercise the whole gate by overriding `authRepositoryProvider` with a fake — no Firebase, all green — alongside a clean `flutter analyze`. Riverpod resolved to 3.3.2 (one API rename handled: `valueOrNull` → `value`). Criterion 3 is cleared by construction: Riverpod is a pure-Dart DI/state library with no platform channels, so it has no interop surface with the native `camera` plugin; the provider-managed camera-controller lifecycle gets its on-device check at F-004/M1. Status flipped Proposed → Accepted; Q-001 closed ([decision-log](../../07-tracking/decision-log.md)).

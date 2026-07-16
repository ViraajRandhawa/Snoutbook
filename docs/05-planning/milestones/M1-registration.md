# M1: Registration

> **Purpose:** Defines milestone M1 — accounts exist and a dog can be registered with photos, nose print, and details, visible from any device.
> **Class:** Living · **Status:** Planned
> **Up:** [Roadmap](../roadmap.md) · **Related:** [M0](M0-foundation.md) · [M2](M2-ai-core.md) · [Flow B](../../01-product/user-flows.md#flow-b--register-a-dog-deliberate)

## Goal

Deliver the write half of the product: a stranger with a phone gives a street dog a durable public identity in ~2 minutes. Everything the AI will later index — photos, nose prints, details — is captured correctly here. M1 also quietly starts the field-photo corpus M2's bake-off needs.

## Implementation phases

1. **Phase 1 — Identity:** [F-002](../features/F-002-accounts-and-auth.md) (accounts, auth gate, sign-in/out)
2. **Phase 2 — Capture:** [F-004](../features/F-004-photo-capture-upload.md) (photo pipeline) → [F-005](../features/F-005-nose-print-capture.md) (nose capture, builds on F-004's pipeline)
3. **Phase 3 — The wizard:** [F-003](../features/F-003-dog-registration.md) (registration flow composing capture + details)
4. **Phase 4 — The payoff:** [F-006](../features/F-006-dog-profile.md) (profile screen rendering what was registered)
5. **Phase 5 — The pack:** [F-015](../features/F-015-paw-pack-chats.md) (breed chat rooms — added to M1 by [ADR-0018](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md); lands here because it shares F-002's identity and nothing else depends on it)

## Features

| ID | Feature | Priority | Status |
|---|---|---|---|
| [F-002](../features/F-002-accounts-and-auth.md) | Accounts & authentication | P1 | Planned |
| [F-004](../features/F-004-photo-capture-upload.md) | Photo capture & upload pipeline | P1 | Planned |
| [F-005](../features/F-005-nose-print-capture.md) | Nose print capture | P1 | Planned |
| [F-003](../features/F-003-dog-registration.md) | Dog registration flow | P1 | Planned |
| [F-006](../features/F-006-dog-profile.md) | Dog profile screen | P1 | Planned |
| [F-015](../features/F-015-paw-pack-chats.md) | Paw Pack Chats (breed chat rooms) | P1 | Active — T1–T7 built 2026-07-15; **dark** until Anonymous auth is enabled (T8) |

## Milestone-level work

- [ ] Firestore + Storage security rules v1 written from the [access table](../../02-architecture/security.md#authorization-firestore--storage-rules), with emulator tests ([Testing Strategy](../../04-engineering/testing-strategy.md#firebase-security-rules))
- [ ] Visual identity minimum decided (theme colors, type scale) and recorded in [Screens](../../01-product/screens.md)
- [ ] Register 5+ real street dogs (dev project) — dogfooding *and* the start of `field-v1`

## Exit criteria

- [ ] Fresh install → create account → register a real dog (photos + nose print + details incl. ear-notch) → **profile visible on a second device** signed in as a different user
- [ ] Registration completes in ≤ 3 min including captures; abandonment leaves no partial public data
- [ ] Duplicate-guard hook point exists in the wizard (inert until M2/M3 wire it)
- [ ] Rules tests pass: non-registrant cannot modify a dog; client cannot write `embedding`/`breedEstimate`
- [ ] All P1 features Done; devlog + dashboard current; tag `v0.1.0`

## Risks specific to this milestone

Nose-macro capture quality on real street dogs — first field contact with R-003; capture-tips UX may need same-milestone iteration · camera plugin device quirks (physical-iPhone testing from day one — camera validated on real iOS hardware via Mac builds, [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md) / [Onboarding](../../04-engineering/onboarding.md)).

## Out of scope for this milestone

Scanning/identification (M3) · breed anything (M2 estimates, M4 display) · My Dogs list (M4 — the profile is reachable via post-registration navigation until then).

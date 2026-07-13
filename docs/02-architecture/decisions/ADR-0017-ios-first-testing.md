# ADR-0017: iOS-first development testing, built on a Mac

> **Purpose:** Records the decision "the app is primarily developed on Windows but exercised/tested on iOS via Mac builds" and why.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0003](ADR-0003-flutter.md) (Flutter; this ADR amends its dev/test-workflow assumptions) · [Frontend Architecture](../frontend.md) · [Onboarding](../../04-engineering/onboarding.md) · [Q-007](../../07-tracking/open-questions.md)

## Decision

Code is written and statically checked on **Windows** (`flutter analyze`, `flutter test`, `ruff`, `mypy`, `pytest`, plus the AI service). The app's **primary manual/device testing target is iOS**, run on a physical iPhone from builds produced on a **Mac** (Xcode + CocoaPods). Android remains a fully supported target of the single Flutter codebase but is **secondary in the development loop** — a quick Android-emulator smoke from Windows, not the acceptance surface.

This ADR governs the **development and testing environment only**. It does **not** decide the V1 **release/market** platform sequencing (the India target market is Android-heavy) — that is reopened as [Q-007](../../07-tracking/open-questions.md) and will be settled before M5 store work.

## Context

The team is solo on Windows, but the developer's convenient physical test rig is an iPhone with access to a Mac for builds. Flutter is one codebase for both platforms ([ADR-0003](ADR-0003-flutter.md)), so most logic, UI, and state behave identically; what genuinely differs — camera capture (the product's core: scan + nose-print macro), permissions, and Firebase native config — must be validated on real hardware. ADR-0003 originally assumed *Windows + a physical Android phone* as the day-to-day loop; that assumption is what changes here. A Windows machine cannot build or run iOS, so an explicit "which machine does what" split is needed before M1's camera work, or camera bugs get found late.

## Alternatives considered

### Option A — iOS-first testing via Mac, dev stays on Windows (chosen)

- **Pros:** Validates on the developer's real device from day one; camera/permission behaviour proven on physical iOS hardware early; keeps fast Windows iteration (analyze/test/AI service) unchanged; Android stays one build away, not a rewrite.
- **Cons:** A Mac is now required in the loop for every device run (not just pre-release); the primary *test* platform differs from the likely primary *market* platform (Android) — mitigated by Android-emulator smoke on Windows and by resolving [Q-007](../../07-tracking/open-questions.md) before release.

### Option B — Android-first testing on Windows (the ADR-0003 status quo, rejected)

- **Pros:** Single machine (Windows) does dev *and* device testing; matches the Android-heavy market; no Mac needed until release.
- **Cons:** Does not match the developer's actual device/rig; iOS-specific camera/permission/config issues surface only near release, exactly where they are most expensive.

### Option C — Emulator/simulator-only, defer physical testing (rejected)

- **Pros:** No Mac or phones needed during early milestones.
- **Cons:** Camera *is* the product ([ADR-0003](ADR-0003-flutter.md) context); emulators cannot validate real capture quality — this is precisely the risk M1 exists to retire ([R-003](../../07-tracking/risks.md)).

## Trade-offs accepted

We accept a Mac dependency inside the everyday development loop (not just at release) in exchange for validating the camera-centric product on real hardware early — and we accept that the primary test platform (iOS) may differ from the primary market platform (Android) until [Q-007](../../07-tracking/open-questions.md) is resolved.

## Reasoning

The product is a camera loop; a defect in capture is a product defect, and it must be caught on real hardware ([Principle 7 — validation over perfection](../../01-product/product-principles.md#7-validation-over-perfection)). Testing on the device the developer actually holds, from the first camera milestone, is the cheapest way to keep that loop honest. Windows keeps the fast inner loop (types, tests, service); the Mac is the device-build station.

## Consequences & long-term implications

- **Onboarding** grows a Mac/Xcode/CocoaPods + Apple Developer path and demotes the "physical Android phone" requirement to optional Windows smoke ([Onboarding](../../04-engineering/onboarding.md)).
- **Milestone device criteria** (M0 boot check, M1 camera validation) now name a physical iPhone via Mac build; Android-emulator smoke is the Windows-side check.
- **Networking wrinkle:** a physical iPhone reaches the Windows-hosted AI service over the LAN by the dev machine's IP, not the Android-emulator loopback `10.0.2.2` ([Environments & Secrets](../../04-engineering/environments-and-secrets.md)).
- **Release/market sequencing is now an explicit open item** ([Q-007](../../07-tracking/open-questions.md)); store accounts (Apple Developer vs. Play) and M5 distribution tracks depend on its answer.

## Reversibility

**Easily reversible.** It is a workflow/priority choice, not code: reverting to Android-first testing changes docs and habits, not the app. Revisit if the Mac becomes unavailable, or if [Q-007](../../07-tracking/open-questions.md) resolves to Android-first release (which would likely pull Android testing back to primary).

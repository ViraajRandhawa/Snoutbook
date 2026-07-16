# Beta Testing Guide

> **Purpose:** Everything a beta tester (and the owner handing them the build) needs: how to install, what to test, what's real vs. demo, and how to report what they find.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Deployment](deployment.md) · [Known Limitations](../07-tracking/known-limitations.md) · [Scope V1](../01-product/scope-v1.md)

## What this beta is

PawID gives dogs — especially Indian community dogs — a persistent digital identity. The beta exercises the full V1 surface as it exists today: **register a dog, see your dogs, scan a dog (demo recognition), and talk to other caretakers in Paw Pack Chats.**

No account setup is needed: tapping **Get started** signs you in anonymously. Your identity persists on the device.

## Installing

**Android (primary):** side-load `app-release.apk` (~53 MB, shared directly by the owner — built from `app/` via `flutter build apk --release`). Settings → allow installs from your file manager/browser if prompted. Android 6.0+.

**iOS:** not yet available — an iOS build requires a Mac ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); it's the top item on the roadmap once one is in reach.

## What to test (the full loop)

1. **Sign in** — tap *Get started*. You should land on Home in a second or two. A visible error with a retry button is a bug worth reporting; a silent hang is a worse one.
2. **Register a dog** — photo first (camera or gallery), then name and details. Your dog should appear under **My dogs** immediately and survive an app restart.
3. **Scan a dog** — point the camera at a dog, line the nose up in the reticle, hold steady; it auto-captures (a manual shutter and gallery pick are always there). **Every result is labelled demo — see below.**
4. **Paw Pack Chats** — open a room (Indies first 🐕), read the house rules (heart icon), post something kind. Then exercise the safety floor on your own message: long-press → delete (it should tombstone to "message deleted" for everyone). Long-press someone else's → report, and block — a blocked person's messages vanish from *your* view only, and they are never told.
5. **Try to break it** — airplane mode mid-flow, backgrounding during a scan, a 1000-character chat message, the same dog registered twice. Honest failure states are the goal; crashes and silent nothings are bugs.

## What's real and what isn't

Honesty is a product principle ([Principle 5](../01-product/product-principles.md#5-honest-machine-humble-claims)), so the same honesty is owed to you:

- **Scan recognition is a demo.** It compares nothing about the photo — matches are made up so the flow can be felt end-to-end. The real AI pipeline is M2/M3 work. The UI labels every result; if you ever see a scan result that *doesn't* say demo, that's a serious bug.
- **The nose reticle can't see noses.** Auto-capture fires on *hold-steady*, not nose detection. It trusts you to aim.
- **Chat, auth, dog registration, and the security rules are real** — real Firebase backend, real per-user identity, server-enforced moderation rules (verified by live probe, 22/22 checks).
- **Dog profiles are publicly readable by design** ([ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md)) — a scan match must be able to show a dog you didn't register. Chat is signed-in-only. Reports are write-only: nobody, including you, can read a filed report back.

## Reporting

Tell the owner directly (message/WhatsApp works). The gold-standard report: **what you did → what you expected → what happened**, plus a screenshot. Crashes, silent hangs, anything that feels dishonest or unsafe, and copy that made you wince are all first-class reports — so is "the room was empty and I left".

Known, accepted gaps are listed in [Known Limitations](../07-tracking/known-limitations.md) — worth a skim so you don't spend an evening re-finding them.

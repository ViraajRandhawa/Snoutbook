# 2026-07-15-001 — Paw Pack Chats, cozy redesign, nose-alignment scan

> **Class:** Append-only · **Status:** Closed
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0018](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) · [F-015](../../05-planning/features/F-015-paw-pack-chats.md) · [Dashboard](../dashboard.md)

## Objective

Owner request, three parts: (1) build **Paw Pack Chats** — breed chat rooms — replacing the beta's community dog directory, which the owner read as a privacy problem while beta testing; (2) redesign the app **cozy and cute**; (3) give the scan screen a **dog-nose overlay** that freezes the camera and scans when a nose is framed.

## What happened

### The premise check (before any code)

The session opened with "find the Paw Pack Chats section in the docs — it was recently added". **It wasn't there.** Repo-wide search found zero matches, no uncommitted changes, no stashes, and every doc file dated 2026-07-13/14. Rather than invent a spec and claim to have found it, this was surfaced; the owner then specified the feature directly. Recorded because a future reader may otherwise wonder which doc the feature came from: **it came from the owner, in-session, on 2026-07-15.**

The search wasn't wasted — it turned up the two things that actually govern the work:

- **The directory was spec drift, not a leak.** [scope-v1](../../01-product/scope-v1.md) only ever sanctioned "Minimal lists: My Dogs (registered by me) and Scan History (my scans)". The beta repurposed `my_dogs_screen.dart` into a browse-all list no scope line authorized. Removing it *restores* spec — no ADR needed for that half.
- **Chat was explicitly out of scope** ("messaging, forums") and contradicted [Principle 1](../../01-product/product-principles.md#1-identity-not-social) and [Security](../../02-architecture/security.md)'s "no user-to-user interaction surface". Per the project's own hard rules that needs an ADR, not a quiet commit.

Owner chose: change scope on the record · build against real auth · ship the full moderation floor.

### Decisions

[ADR-0018](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) (Accepted) — chats in V1, directory out. It **names the Principle 1 amendment explicitly** (the principle's own text demands the non-quiet path) and bounds it with six testable invariants: no likes/counts, no user profiles, no DMs, no feed/ranking, no dog-profile comments ever, seeded rooms only. Two honest notes are written into it rather than left implied:

1. **Removing the directory did not make dog data private.** [ADR-0012](../../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md) stands; `allow read: if true` on dogs is deliberate and load-bearing. A browse *surface* was deleted, not an access *grant*.
2. **Chat enlarges the privacy surface it was asked to shrink.** A directory exposes dogs; a room exposes people, in their own words.

### Built

- **Chat (F015-T1–T7):** `data/chat/` models + repository; `features/chat/` room list (S-12), room (S-13), house rules (S-14); report/block/delete-own; tombstones; blocked-author filtering; seed script (`tools/seed_chat_rooms.js`, 5 rooms, Indies first per Principle 4).
- **Rules:** `firestore.rules` rewritten — chat read is signed-in (**not** public, unlike dogs), `authorId == uid` enforced server-side, messages immutable except a strict tombstone, `reports/` **write-only at every uid**, blocks owner-only. Also **repaid the beta's open `dogs` create rule** now that real auth exists.
- **Cozy identity:** `core/theme/app_colors.dart` + rewritten `app_theme.dart` — warm cream/honey/sage/blush, cocoa text, 26px radii, soft warm shadows, Quicksand/Nunito. Applied across home, my-dogs, scan, sign-in, chat. `danger` stays the most saturated colour in the palette: cosiness stops where safety starts.
- **Nose overlay:** `nose_overlay.dart` (nose-silhouette reticle + nostril/philtrum hints + steadiness arc), `steadiness_detector.dart` (pure Dart), `nose_camera_view.dart` (live `camera` preview, YUV luma frame-diff, auto-freeze on hold-steady, manual shutter always available, permission/no-camera/failure states with gallery fallback).

### The honesty constraint on the nose overlay

The ask was "freeze when the nose is in frame". **Nothing on-device can detect a nose** — F-008 is M2, and Ultralytics is banned by [dependencies.md](../../04-engineering/dependencies.md). So the trigger is what's actually computable: **frame-to-frame stillness** from the camera's luma plane. The user aims; the app waits for a shot worth taking. Copy says "hold steady", never "nose detected" ([Principle 5](../../01-product/product-principles.md#5-honest-machine-humble-claims) · [TD-BETA-NOSE](../tech-debt.md)). Nose *matching* remains out of V1 regardless ([ADR-0009](../../02-architecture/decisions/ADR-0009-nose-print-capture-now.md)).

### Two real bugs, both found by running the thing

1. **Report sheet overflowed by 55 px** — six reason tiles didn't fit a short screen, so the last reasons were unreachable *on the safety surface*. Caught by a widget test. Now scrollable + height-capped.
2. **Sign-in failure was invisible.** Swapping `FakeAuthRepository` → `FirebaseAuthRepository` exposed a latent router bug: `redirect` returned `null` on `hasError`, stranding the user on the splash spinner **forever**, and `SignInScreen` never rendered the error at all. Fakes never fail, so it had never surfaced. Found by clicking "Get started" in a real browser against the real backend. Fixed: auth errors route to sign-in, which now shows why, with a retry.

   Chasing it further paid off — the backend returns **`CONFIGURATION_NOT_FOUND`** (Identity Platform never initialized), *not* the `operation-not-allowed` I'd guessed at, so the first mapping fell through to a generic message. Verified via the real `accounts:signUp` 400 and mapped properly. The app now names the exact console fix: *Authentication → Get started → Sign-in method → Anonymous → Enable*.

## Gates

`flutter analyze` clean · **27 tests pass** (was 7: +chat behaviour incl. moderation, +steadiness unit tests, +2 auth-failure regressions) · `flutter build web` green · sign-in error path verified end-to-end in Chrome against `pawid-app-dev`.

Not run: Firebase emulator rules tests ([TD-CHAT-RULES](../tech-debt.md) — **S1, still owed**) · no device/iOS run (needs a Mac, [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md)) · nose auto-capture never exercised on real hardware (web has no image stream; the stillness *rule* is unit-tested, the *camera path* is not).

## What this leaves

**The app is dark until a human clicks one button.** `main.dart` now uses real auth; Anonymous sign-in is not enabled on `pawid-app-dev`, so sign-in fails (visibly, now) and nothing past it is reachable — chat included. That was the chosen trade ("build against real auth; you flip the switch"), and it's F015-T8.

Also owed before anyone tests chat: the rules emulator suite (F015-T9), room seeding (`node tools/seed_chat_rooms.js`), and a human read of the house-rules copy.

## Next session

1. **Enable Anonymous auth in the console** — one click; unblocks the entire app and everything below.
2. Seed the rooms, then verify chat end-to-end (post → delete → report → block).
3. **Emulator-test the chat rules** (TD-CHAT-RULES) — reasoned ≠ verified, and this is the highest-consequence untested code in the repo.
4. Field-test the nose overlay on a real dog: does hold-steady auto-capture fire, or does the dog leave first?

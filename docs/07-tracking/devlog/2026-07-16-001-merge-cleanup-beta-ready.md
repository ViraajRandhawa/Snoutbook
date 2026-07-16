# 2026-07-16-001 — Single-branch main, app live, beta-ready

> **Class:** Append-only · **Status:** Closed
> **Up:** [Devlog Index](README.md) · **Related:** [F-015](../../05-planning/features/F-015-paw-pack-chats.md) · [Beta Testing Guide](../../06-operations/beta-testing.md) · [Dashboard](../dashboard.md)

## Objective

Owner request, two parts: (1) consolidate everything into `main` — verify first, then delete every other branch and worktree; (2) finish whatever stands between the repo and an official beta tester exercising every planned feature.

## What happened

### Git consolidation → single-branch state

- **Verified before merging** (the owner's explicit condition): re-ran the gates on the F-015 branch tip (`d72cc0e`) — `flutter analyze` clean, 27/27 tests. The branch was a clean fast-forward off `main`.
- **F-015 landed via PR [#2](https://github.com/ViraajRandhawa/PawID/pull/2)** (was sitting in draft; marked ready, merge-commit merge, matching the beta-slice precedent). `main` = `de50a4e`.
- The **F001-T2 worktree branch needed no merge** — `git cherry` looked unmerged, but its content is byte-identical to squash-merged PR #1 (`69b3dd8`); diffstat-verified before deletion.
- **Deleted:** both worktrees (`feat-F001-T2-env-switch`, `feat-paw-pack-chats-cozy-ui`), both local branches, and remote branches `feat/F-015-paw-pack-chats` + `feat/beta-vertical-slice`. End state: **`main` is the only branch, local and remote**, equal to `origin/main`.

### The app is no longer dark

Last session ended with "the app is dark until a human clicks one button." The button got clicked — [TD-BETA-AUTH](../tech-debt.md) is **Repaid** (first row ever in the Repaid table): Identity Platform config live, `anonymous.enabled: true`, verified first at the REST level (`accounts:signUp` returns a real token) and then end-to-end.

### Verified end-to-end, in a real browser, against the real backend

Fresh `flutter build web` served locally, driven in Chrome:

- **Sign-in works** — Get started → real anonymous session → Home. The screen that stranded users forever last session now just… works.
- **Chat works** — room list (5 rooms, Indies first) → Indie Pack → posted as "Warm Visitor" → message rendered from the live stream. **AC1 verified.** Test message admin-deleted afterwards (clients still can't hard-delete; the admin path is the maintainer path per [TD-CHAT-MOD](../tech-debt.md)).
- **Live rules re-probed: 22/22** (`tools/probe_chat_rules.js`) — spoofing, forged reports, cross-user block writes, oversize bodies: all rejected by the deployed rules.
- **Scan screen** — live camera preview on web, nose reticle + "line up their nose" + gallery fallback + manual shutter all render; demo-recognition banner present. (Shutter deliberately not pressed under automation — it would capture the owner's webcam.)
- **Register / My dogs / house rules** all render; register is photo-first as designed (native file picker can't be driven by automation; flow was human-verified in the 2026-07-14 beta and F-015 only restyled it).
- **Zero-dogs scan edge** confirmed safe in code: `MockRecognitionService` returns a clean `noMatch` for an empty candidate list.

**Not verified in-browser:** long-press moderation UI (report/block/tombstone sheets) — desktop browser automation can't hold a press, and Flutter web ignores synthetic pointer events. The gesture is widget-tested and the rules beneath it are probe-verified; still, **one manual long-press on a real device** is owed before handing the build over.

### Beta packaging

- **`app-release.apk` built — 53 MB** (vs. 155 MB debug), debug-signed per the gradle note, installable on any Android 6.0+ device. This is the artifact to hand the tester.
- **[Beta Testing Guide](../../06-operations/beta-testing.md) written** (new doc, indexed): install steps, the full test loop, the honesty ledger (what's real vs. demo), reporting etiquette.
- Small polish: Labrador Lounge's 🦴 rendered as a tofu box on Flutter web (missing from the bundled emoji subset) — seed swapped to 🐶 and re-seeded; the open room list updated live mid-session, which incidentally proved the realtime listener. House-rules 🩺/🔒 render monochrome on web (color on Android); cosmetic, not worth chasing.
- **Deliberately not done: public web deploy.** Firebase Hosting would give the tester a URL, but it also makes the dev backend reachable by anyone with the link — that's an owner decision, not a session default.

## Gates

`flutter analyze` clean · 27/27 tests (run pre-merge on the identical tree) · `flutter build web` green · `flutter build apk --release` green (53 MB) · live rules probe 22/22 · AC1 verified live.

## What this leaves

1. **Hand over the APK** with the [Beta Testing Guide](../../06-operations/beta-testing.md) — after one manual long-press check (report/block/tombstone sheet) on a device.
2. **F015-T9** — the hermetic emulator rules suite still owed (needs a JDK); the probe is a smoke test, not regression cover.
3. **F015-T10 / field reality** — do rooms get used? Does nose auto-capture fire on a real dog?
4. **iOS build** still needs a Mac (ADR-0017) — unchanged top blocker for the other half of the device story.

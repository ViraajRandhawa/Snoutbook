# 2026-08-01 · Session 004 — The Android release path, and the key that wasn't there

> **Objective:** Get PawID onto the Google Play Store from the Windows box, now that the Mac is gone and the Play developer account is paid for.

**Outcome:** Everything that can be done without a browser session is done. A signed, verified `app-release.aab` exists; every Play asset exists; the public site is written; the Play runbook exists where there was none. **The app also ran on Android for the first time in this project's history.** Three items remain, all needing the owner's login.

---

## What actually happened

### The keystore was gone, and that was the good news

The session started by following CLAUDE.md's sync ritual, which was clean and level. Reading the store pack turned up the thing that mattered within minutes: [release-signing.md](../../06-operations/store-submission/release-signing.md) said the Android upload keystore lived at `~/.pawid-keys/pawid-upload.jks` **on the Mac**, and the previous commit is literally titled *"No more mac"*. It was not on this box, not in the repo, and had never been backed up — owner task 6 had asked for exactly that and it had not happened.

Owner confirmed: gone. So a new one was generated here — PKCS12, RSA 4096, `CN=PawID`, valid to 2053.

**This was safe only because nothing had ever been uploaded to Play.** Before a first upload an upload key is disposable; after it, it is fixed for the life of the package name and no support ticket recovers it. The project got its one free loss. That is now the most urgent item on [owner-tasks.md](../../06-operations/store-submission/owner-tasks.md), rewritten to say so.

The new fingerprints were registered on `pawid-app-prod2`. The old ones are still there and are inert — deliberately left rather than deleted, since removing them gains nothing and is irreversible if the Mac ever resurfaces.

> **A small measured gotcha, recorded because it cost real time:** `firebase apps:android:sha:create` **fails for SHA-1 when the fingerprint has colons**, with the misleading message `Creating Android SHA certificate undefined…`, while the *same* colon-separated form succeeds for SHA-256. Pass SHA-1 without colons.

### The toolchain was broken in a way that produced a valid artifact anyway

`flutter doctor` flagged cmdline-tools missing and SDK licences unaccepted. The first `flutter build appbundle` ran Gradle to completion in 886 seconds, wrote a perfectly good `.aab`, and **then exited 1** with *"Release app bundle failed to strip debug symbols from native libraries"*.

That is a nasty failure shape: a non-zero exit *after* the artifact exists. A less careful session would either have shipped the unstripped bundle without noticing the error, or thrown away a working build. Installing cmdline-tools into `%ANDROID_HOME%\cmdline-tools\latest` and accepting the licences fixed both the doctor rows and the strip step; the rebuild exits 0.

### The screenshots would have been rejected

The eight screenshots captured on 2026-07-31 are 1320 × 2868 — **1:2.173**. Apple accepts that. **Play's phone-screenshot limit is 2:1**, and no amount of rescaling fixes an aspect ratio.

The first fix attempt padded them onto a 1320 × 2640 canvas, and the script's own guard rejected it — the source is *taller* than 2:1, so vertical padding cannot help. The correct move is to grow the **width**: 1434 × 2868 is exactly 2:1, pads 57 px of cream down each side, and copies every original pixel untouched. Cropping was the alternative and would have cut 228 px — on these captures, either the status bar or the primary action at the foot of the screen.

`tools/make_play_assets.py` also draws the mandatory 1024 × 500 feature graphic and the 512 Play icon, importing the paw mark from `make_icons.py` rather than redrawing it, so the listing and the launcher icon cannot drift apart.

> **Two defects were caught by looking at the generated PNG rather than trusting the code.** The first cut hard-coded type sizes and the tagline ran clean off the right edge. The second fitted the type to the line with the most *characters* — which is not the widest line, because proportional type. Both are now fitted by measurement, with a hard guard that raises rather than silently clipping. Fixing `make_icons.py` to take explicit colours was verified non-breaking by regenerating all 25 icons and confirming `git status` was empty.

### The privacy policy promised something the code does not do

[privacy-policy.md](../../06-operations/store-submission/privacy-policy.md) carried a flag from session 003 saying the scan-history claims were not true. Rather than take that on trust, it was checked: the **only** reference to a `scans` collection anywhere in `app/lib` is the *deletion* path reading it (`account_deletion_repository.dart:100`), and `storage.rules:60` denies deletes outright. Nothing writes scan records. F-011-T7 is open.

So the published site omits both claims, and [data-declarations.md](../../06-operations/store-submission/data-declarations.md) drops "scan records" from the user-generated-content row. **Declaring data you do not collect is as much a mismatch as omitting data you do** — and Play compares the form against the policy. All three artifacts now agree, with a note in each to restore the claims in the same commit when F-011-T7 lands.

### PawID ran on Android for the first time

[ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md) made iOS the test platform, and Windows had only ever run gates. Nobody had ever launched this app on Android — and the plan was to publish it to an Android store.

A debug build (`ENV=dev`, so prod was never touched) went onto an `android-37` emulator:

| Checked | Result |
|---|---|
| Launches, no native crash | ✅ process alive, no `FATAL`/`AndroidRuntime` |
| Firebase initialises | ✅ reached the auth screen |
| Anonymous sign-in | ✅ home screen rendered |
| Firestore read + rules | ✅ all 13 seeded Paw Pack rooms listed, no `permission-denied` |
| Layout / theme | ✅ renders correctly |

**And it surfaced something the store pack had not noticed:** `firebase apps:android:sha:list` on **`pawid-app-dev2` returns no fingerprints at all**. Not a stale one — none. Google Sign-In has therefore never worked on Android in any environment, and could not have.

That connects to the trap most likely to actually bite this release: **Play App Signing re-signs the bundle with Google's key**, so every Play install carries a fingerprint Firebase has never seen. Google Sign-In will work perfectly in the local release build and fail for every tester. It is now [runbook Phase 5.3](../../06-operations/store-submission/play-store-runbook.md), owner task 7a, and a red block in release-signing.md, because it is the kind of thing that gets diagnosed as "the app is broken".

---

## Gates

Measured today on this machine, not remembered:

| Gate | Result |
|---|---|
| `flutter test` | **128/128** |
| `flutter analyze lib test integration_test test_driver` | clean |
| Release bundle | `app-release.aab`, 58.6 MB, exit 0 |
| Signature | `Owner: CN=PawID`, SHA-1 `33:2A:05:64…` — **not** `CN=Android Debug` |
| Manifest | `minSdk 24`, `targetSdk 36`; no `ACCESS_FINE_LOCATION`, no `RECORD_AUDIO`, no background location |
| Android toolchain | `flutter doctor` Android row green |
| Icon regeneration | 25 icons byte-identical after the `make_icons.py` change |

---

## What was created

- `docs/06-operations/store-submission/play-store-runbook.md` — the Play sequence, which did not exist
- `docs/06-operations/store-submission/site/` — support, privacy and account-deletion pages, ready to push
- `tools/make_play_assets.py` — Play icon, feature graphic, 2:1 screenshots
- `docs/06-operations/store-submission/assets/play/` — the 10 generated assets

## What is left, and all of it needs the owner

1. **Back up the keystore.** Two files, one password manager. The window in which losing it is survivable closes at the first upload.
2. **Check whether the 12-tester / 14-day closed-testing gate applies** to the Play account. If it does, it is the Android critical path and the clock should start today.
3. **Publish the site** and put the three URLs into the console.

Then Phase 5.3 — Play's app-signing SHA into Firebase — before telling any tester to install.

## Honest notes

- **The app has still never run on a real Android phone.** An emulator has no camera, no Play-installed signature, and no GPU quirks. Camera, registration, scan and account deletion are all unproven on Android; [F014-T4](../../05-planning/features/F-014-account-management.md) remains open on every platform.
- **The project is at M1 of 6**, and [the roadmap](../../05-planning/roadmap.md) puts store work at M5. `field-v1` does not exist and [R-004](../risks.md) is unresolved. None of that blocks *internal and closed testing* — which is the fastest honest way to answer R-004 — but it is a real argument against the production rollout.
- **[Q-007](../open-questions.md) got answered by circumstance, not by choice.** Android-first is now the route because the Mac is gone and Play is paid for. The knock-on is that **[ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md) is now contradicted by the only machine that exists** and needs superseding. Not done this session; flagged on Q-007.
- **[BUG-032](../bugs.md) still ships open** by the owner's decision.

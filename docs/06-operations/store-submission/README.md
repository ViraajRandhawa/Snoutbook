# Store Submission Pack

> **Purpose:** Everything needed to submit Snoutbook to the App Store and Google Play — the copy, the declarations, the signing, and an honest list of what still blocks submission.
> **Class:** Derived (index + status) · **Status:** Active
> **Up:** [Operations](../) · **Related:** [Release Checklist](../release-checklist.md) — the *gate*; this pack is the *paperwork*

Assembled 2026-07-31. The [Release Checklist](../release-checklist.md) decides whether Snoutbook is *fit* to ship; this pack is what the two consoles ask for once it is.

## Contents

| File | What it is |
|---|---|
| [play-store-runbook.md](play-store-runbook.md) | **The Android sequence** — account gate, signing, declarations, upload, testing tracks, rollout. Start here for Play |
| [app-store-1.0.md](app-store-1.0.md) | **iOS 1.0, now (2026-11-27)** — the review audit, the decisions, and the owner's steps in order. Start here for the App Store |
| [app-store-runbook.md](app-store-runbook.md) | **The iOS sequence** — enrolment, signing, upload, TestFlight, review |
| [testflight-ci.md](testflight-ci.md) | **iOS with no Mac** — API-created signing + GitHub macOS runner → TestFlight. Replaces runbook Phases 2.2 and 3 |
| [site/](site/README.md) | Pointer: the public pages both stores require are live at <https://www.snoutbook.in> |
| [owner-tasks.md](owner-tasks.md) | **What needs *you*** — the browser sessions, payments and decisions no session can do, each with the reason |
| [prod-setup.md](prod-setup.md) | The production environment: what exists, the commands that built it, how to re-verify |
| [listing-copy.md](listing-copy.md) | Names, descriptions, keywords, review notes, screenshot specs — every field within its character limit |
| [pick-the-dog-copy-draft.md](pick-the-dog-copy-draft.md) | Draft wording for picks (listing, review notes, privacy, first-pick note); not live, waits on Q-006 |
| [privacy-policy.md](privacy-policy.md) | Pointer: the policy and terms are `site/privacy.html` / `site/terms.html`, live at snoutbook.in. Both stores require the policy URL before submission |
| [supabase-legal-drafts.md](supabase-legal-drafts.md) | Draft, unpublished: the privacy-policy, label and APNs text that changes at the Supabase cutover (ADR-0049) |
| [data-declarations.md](data-declarations.md) | Play Data Safety, Apple Privacy Nutrition Labels, content rating, permissions, export compliance |
| [release-signing.md](release-signing.md) | Keystore location, signed-build commands, signature verification, iOS certificate situation |
| `assets/app-icon-1024.png` | Apple store icon, 1024×1024, no alpha: a copy of the app's own icon (`AppIcon.appiconset`) |
| `assets/play/` | Play icon (512), the same picture. How the store pictures are made: [listing-copy.md § Screenshots](listing-copy.md#screenshots) |

---

## 🟢 Android is now the near path — read this first (2026-08-01)

**The project has pivoted to shipping Android first.** The Mac is gone, so iOS is blocked behind a purchase *and* a machine; Android is blocked behind neither. What changed on 2026-08-01:

- The upload keystore was **lost with the Mac and regenerated** on Windows, and its new fingerprints are registered on prod Firebase. Safe only because nothing had ever been uploaded to Play — [release-signing.md](release-signing.md).
- A **signed, verified `app-release.aab`** exists (58.6 MB, `CN=PawID`, `targetSdk 36`, no fine location, no `RECORD_AUDIO`).
- Every **Play graphic** now exists, including the mandatory feature graphic and screenshots re-canvassed to 2:1 — the originals were 1:2.173 and **Play would have rejected them**.
- The **public site** (privacy, deletion, support) is written and ready to push.
- The **[Play runbook](play-store-runbook.md)** exists, where before there was none.

What blocks Android now is in [owner-tasks.md](owner-tasks.md): backing up the keystore (item 6), finding out whether the 12-tester/14-day gate applies (item 7), and publishing the site (item 9). None needs a Mac; none needs Apple.

- **The app ran on Android for the first time**, on an emulator: launches, initialises Firebase, signs in anonymously, and reads all 13 chat rooms out of Firestore with no `permission-denied`. Detail in [runbook § the Android smoke test](play-store-runbook.md#the-android-smoke-test-2026-08-01).

**Still unproven on Android, and it matters:** camera, registration, scan, and account deletion have never run on Android — and **Google Sign-In has never worked on Android anywhere**, because `pawid-app-dev2` has no SHA fingerprints registered at all. An emulator also has no real camera and no Play-installed signature. Internal testing (runbook Phase 6.1) is where that gets found, which is why the runbook refuses to skip it.

---

## 🟡 iOS submission is blocked — four things, all of them human

**Cleared 2026-07-31 (later the same day):** in-app account deletion is built ([F-014](../../05-planning/features/F-014-account-management.md) T1/T2/T3/T5), the black-dog detector defect is fixed and verified in production ([BUG-029](../../07-tracking/bugs.md)), and eight screenshots are captured from the real app at 6.9" (removed 2026-12-26, they showed the old app). What remains is below.

Nothing below is a formatting nit; each one independently prevents a release.

### 1. No Apple Distribution certificate — *needs the owner, cannot be fixed from the repo*

The Mac has one identity: `Apple Development: viraajrandhawa27@gmail.com (4WM477A9G6)`, team `CHU4DVSB5W`. A Development certificate cannot sign an App Store build. That requires a paid **Apple Developer Program** membership (US$99/yr), which then unlocks the Distribution certificate and the App Store provisioning profile.

Same shape on the other side: a **Google Play Developer** account (US$25 one-off) plus an app record. Neither can be created from here.

### 2. Play still needs a **web** account-deletion URL, and nothing is device-verified

In-app deletion now exists and is reachable at Settings → Delete my account. Two gaps remain:

- Play's Data deletion policy wants a **publicly reachable URL** as well as the in-app route. It can be a section of the published privacy policy; it cannot be absent.
- [F014-T4](../../05-planning/features/F-014-account-management.md) (post-deletion verification tooling) is open, and **the flow has never been run against a real account on a device** — only against fakes in `test/account_deletion_test.dart` and the emulator. This project has been burned twice declaring things done from code review; treat deletion as unverified until a throwaway account has actually been deleted and its dogs checked for "Registered by a neighbor".

### 3. ~~Feature graphic still missing~~ — **cleared 2026-08-01**; only the scan-result shot remains

> The pictures below are gone since 2026-12-26: they showed PawID and the old paw icon. Today's: [listing-copy.md § Screenshots](listing-copy.md#screenshots).

Eight real screenshots are captured at 1320 × 2868 (6.9", alpha-free) in `assets/screenshots/`, and `assets/play/` now holds the Play variants: the **1024 × 500 feature graphic**, the 512 icon, and the same eight shots re-canvassed to **1434 × 2868** because Play rejects phone screenshots taller than 2:1.

Still outstanding: there is **no scan-result shot**, deliberately — it needs a genuine scan, and staging a match card with an invented confidence is exactly the over-claiming [Principle 5](../../01-product/product-principles.md) forbids. Capture it during the next real field test.

### 4. The product is at M1 of 6 — *the honest one*

[Roadmap](../../05-planning/roadmap.md) puts store work in **M5**. M2's kill-or-commit AI gate has not been passed, `field-v1` does not exist, and [R-004](../../07-tracking/risks.md) (can embeddings separate similar Indies?) is unresolved by measurement on real Indian street dogs. Of the [Release Checklist](../release-checklist.md)'s three hardest gates, **prod infrastructure is now met** (2026-08-01); a re-run field protocol and zero open S1/S2 are not — [BUG-032](../../07-tracking/bugs.md) is open by decision, to be patched after release.

None of this blocks **TestFlight**, and TestFlight with real users on real streets is the fastest honest way to answer R-004. It is the *public* launch this argues against.

Also unanswered and needed *before* listing work: [Q-002](../../07-tracking/open-questions.md) (is "Snoutbook" the release name? trademark unchecked), Q-005 (deletion/dispute semantics), Q-006 (scan-photo retention consent wording), Q-007 (iOS-first, Android-first, or both).

## What is ready

- ✅ Signed-release Android config + upload keystore ([release-signing.md](release-signing.md)) — replaces debug signing
- ✅ iOS privacy manifest `PrivacyInfo.xcprivacy`, wired into the Xcode target
- ✅ `ITSAppUsesNonExemptEncryption=false` — stops the export question on every upload
- ✅ Real app icons on both platforms, iOS alpha-free (stock Flutter icons are a rejection)
- ✅ App metadata: bundle display name `Snoutbook`, real pubspec description
- ✅ Listing copy, privacy policy, and every console declaration, drafted from what the code does
- ✅ iOS release builds clean (`Runner.app`, 48.9 MB); signed Android App Bundle builds and verifies as `CN=PawID`
- ✅ **In-app account deletion** (F-014) with a typed-DELETE confirmation that states what survives before you commit
- ✅ **Eight real screenshots** at 6.9", captured from the running app ([listing-copy.md § Screenshots](listing-copy.md#screenshots))
- ✅ `RECORD_AUDIO` stripped from the Android manifest — the camera plugin merged it in although the app never records
- ✅ **Production backend, end to end** (2026-08-01) — `pawid-app-prod2` billed, provisioned, rules + indexes + storage deployed, Auth live, and the AI service running at `https://pawid-ai-91690328901.asia-south1.run.app` with auth enforced. `--dart-define=ENV=prod` now selects the prod Firebase project as well as the prod service. Details: [prod-setup.md](prod-setup.md)
- ✅ **iPhone-only** target (2026-08-01): `TARGETED_DEVICE_FAMILY` was `"1,2"`, which would have made a 13" iPad screenshot set mandatory and put the app in front of a reviewer on hardware it has never been run on

## Order of operations

For iOS, the full sequence with commands and console steps is [app-store-runbook.md](app-store-runbook.md) — enrolment first, because it is the only step with a multi-day queue.

Play has no runbook yet. Its shape is the same, with two differences: the 1024 × 500 feature graphic is mandatory, and the Data deletion policy wants a **publicly reachable URL** in addition to the in-app route.

Either way: upload to **internal testing tracks first** (Play internal testing / TestFlight), never straight to production.

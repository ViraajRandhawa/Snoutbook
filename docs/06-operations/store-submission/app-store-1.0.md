# App Store 1.0 — Submission Sheet

> **Purpose:** Where Snoutbook 1.0 for iOS stands against App Store review, the decisions it needs, and the owner's steps in order.
> **Class:** Derived (status + checklist; the copy lives in [listing-copy.md](listing-copy.md), the answers in [data-declarations.md](data-declarations.md)) · **Status:** Active (2026-11-27)
> **Up:** [Store Submission Pack](README.md) · **Related:** [TestFlight CI](testflight-ci.md) · [App Store Runbook](app-store-runbook.md)

Audited on 2026-11-27 against `build/round5` at `b88094b`, the workflow runs on GitHub, and the live site. Nothing was uploaded or submitted.

## Where it stands

| Area | State | Notes |
|---|---|---|
| Signing and upload | ✅ Works | Run 146 (25 Nov) built, signed and uploaded build **1461** with no errors. One warning: from April 2027 uploads need the iOS 27 SDK (Xcode 27) |
| Bundle ID / version | ✅ | `com.snoutbook.app`, marketing version `1.0.0` from `pubspec.yaml`, build number = `run_number × 10 + attempt` |
| Which backend the build talks to | ⚠️ **Decision needed** | Build 1461 was **`ENV=dev`**. `ENV=prod` still points at the Cloud Run service that closed with the Google billing account on 16 Nov ([BUG-042](../../07-tracking/bugs.md)). See [Decisions](#decisions) |
| Icons, launch screen | ✅ | Real icon set, alpha-free 1024; `LaunchScreen.storyboard` |
| iPhone only, portrait | ✅ | `TARGETED_DEVICE_FAMILY = 1`, so no iPad screenshots are needed |
| Permission strings | ✅ Fixed in this PR | Camera and photo library were fine. The location string described the old pin sizes (150 m / 1 km); pins are ~38 × 19 m since ADR-0033 |
| Privacy manifest | ✅ Fixed in this PR | Added **Precise Location** (the dog pin), kept Coarse Location (the ~5 km area); required-reason API: UserDefaults `CA92.1` only |
| Export compliance | ✅ | `ITSAppUsesNonExemptEncryption = false` |
| Sign in with Apple (4.8) | ✅ | Beside Google, iOS only; entitlement checked in the signed IPA by the workflow. `tools/asc_signing.py setup` now also turns the capability on, so a rebuilt App ID can't lose it |
| Account deletion (5.1.1(v)) | ✅ in app · ⚠️ revocation | In-app, no email needed. Apple token revocation only works once the Sign in with Apple key is set in Firebase (owner step 3) |
| User-generated content (1.2) | ✅ | Comments: blocklist before posting, report, block, 24-hour moderation inbox, contact details on the support page |
| Sign-in required (5.1.1(v)) | ⚠️ Risk | No guest access since [ADR-0050](../../02-architecture/decisions/ADR-0050-no-guests-one-account.md): the map and scan need an account, and App Review needs a demo account |
| Debug or placeholder content | ✅ None found | The admin review screen shows only for an admin claim |
| Scan shows the wrong dog past 200 dogs | ✅ Fixed in this PR | [BUG-040](../../07-tracking/bugs.md), flagged "before the first public release" |
| Listing copy, App Privacy, age rating | ✅ Written | [listing-copy.md](listing-copy.md) (Apple section), [data-declarations.md](data-declarations.md) (Apple labels, age rating) |
| Public pages | ✅ Live | `https://www.snoutbook.in` with `/privacy`, `/terms`, `/support`, `/delete-account` (Vercel `snoutbook-site`, production READY from `build/round5`; since 2026-12-01 with the privacy policy of 25 November 2026) |
| Screenshots | ❌ Needed | The August set shows screens that no longer exist. See [Screenshots](#screenshots) |

## Decisions

1. **Backend for the store build — open, the owner's call.** Today everything that works runs on one stack: Firebase `pawid-app-dev2`, scans on berry with Modal as the fallback ([ADR-0032](../../02-architecture/decisions/ADR-0032-ai-service-on-berry.md)). Prod (`pawid-app-prod2`) has no scan service since Cloud Run closed, and no one has checked what state its Firebase project is in.
   - **A. Ship on the working stack (recommended).** Build the App Store binary with `env: dev`. Nothing new to stand up and it is the stack TestFlight has exercised. Costs: test dogs in `dev2` become visible to the public (clean them up first), and later experiments need the emulator or a new test project instead of `dev2`.
   - **B. Stand prod up first.** Deploy rules and indexes to `prod2`, turn on Apple and Google sign-in there, make a service-account key, run a second Modal app (and later a Pi) against it, and point `ENV=prod` at it. Cleaner split, several hours of console work, and a backend nobody has tested.
2. **Availability: India only for 1.0.** The policy is written for the DPDP Act, scans go to berry in India first, and leaving the EU out means no Digital Services Act trader declaration. Widen later.
3. **Licence: Apple's standard EULA.** The site's Terms still apply. A custom EULA would bring Apple's minimum terms, including a postal address, which the site does not publish.
4. **Age rating: 18+ by override**, to match the in-app 18+ gate ([data-declarations.md](data-declarations.md#apple-age-rating-app-information--age-ratings-2026-questionnaire)).

## Screenshots

Apple wants 3 to 10 at 6.9" (1320 × 2868). The quickest honest set is from the owner's own iPhone on the TestFlight build, with real dogs: the eight screens listed in [listing-copy.md § Screenshots](listing-copy.md#screenshots). A smaller iPhone's shots are re-canvassed to 1320 × 2868 by script (the same way `tools/make_play_assets.py` made the Play set), so the phone's size doesn't matter. The fake-data screen tour from PR #51 is for checking layouts, not for the store.

## Owner steps, in order

Everything not listed here is done or will be done by a session.

1. **Choose the backend** (A or B above).
2. **App Store Connect → Snoutbook**: paste the Apple section of [listing-copy.md](listing-copy.md) (version page and App Information), answer **App Privacy** from [data-declarations.md](data-declarations.md) (seven data types, no tracking), answer **Age Ratings** and set the 18+ override, set **Pricing** to free and **Availability** to India. Fill **App Review Information**: your name, phone and email, "Sign-in required" on with the demo account, and the notes from listing-copy.md.
3. **Firebase console, the chosen project → Authentication → Sign-in method → Apple**: make sure it is enabled and holds a Sign in with Apple **key** (Apple Developer → Keys → + → Sign in with Apple; enter the Key ID, Team ID and the `.p8`). Without it, deleting an Apple-login account leaves its Apple tokens live, which 5.1.1(v) asks us to revoke.
4. **Screenshots**: on the TestFlight build, take the eight shots listed in listing-copy.md and send them in the chat. A session sizes them and gives back the upload set.
5. **Say yes to the App Store build.** A session then runs **iOS TestFlight** with the chosen `env` and `upload: on`.
6. **Check that build on your phone** (about 10 minutes): Sign in with Apple, a scan, adding a dog, and deleting a throwaway account.
7. **Say yes to submit.** Then in App Store Connect: pick the build on the 1.0 page and press **Add for Review → Submit**. Review usually takes one to three days.

## Waits on the owner's yes

- Build for TestFlight with the release `env` (step 5).
- Submit for review in App Store Connect (step 7).

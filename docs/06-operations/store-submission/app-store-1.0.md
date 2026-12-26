# App Store 1.0 — Submission Sheet

> **Purpose:** Where Snoutbook 1.0 for iOS stands against App Store review, the decisions it needs, and the owner's steps in order.
> **Class:** Derived (status + checklist; the copy lives in [listing-copy.md](listing-copy.md), the answers in [data-declarations.md](data-declarations.md)) · **Status:** Active (2026-11-27)
> **Up:** [Store Submission Pack](README.md) · **Related:** [TestFlight CI](testflight-ci.md) · [App Store Runbook](app-store-runbook.md)

## 2026-12-25: getting ready to submit (sb50)

The owner decided to submit. This replaces the lists below where they differ.

- **Text:** new and approved, in [listing-copy.md](listing-copy.md). The description, keywords, promotional text and subtitle are in App Store Connect since 25 December. The description there still leaves out that notifications about dogs nearby store the areas around the phone; the new wording is in listing-copy.md, approved on 26 December, and has to go up before anything is submitted. The review notes follow when the demo dogs are live and the build has the word filter for dog names (#288).
- **Screenshots:** made in CI from the app's own screens ([how](listing-copy.md#screenshots)), not on the owner's phone.
- **App Privacy:** eleven types, in [data-declarations.md](data-declarations.md).
- **Backend:** Supabase, build with `env=dev`. The Firebase choice under [Decisions](#decisions) is settled.
- **Reviewer outside India:** three demo dogs near Apple Park, because the map there is empty otherwise. They are removed after the review.
- **Still open for the owner:** the Sign in with Apple key on berry (step 3 below), the demo account, the review contact, App Privacy (web only), and the yes to build and to submit.

Audited on 2026-11-27 against `build/round5` at `b88094b`, the workflow runs on GitHub, and the live site. Nothing was uploaded or submitted.

## 2026-12-16: what App Store Connect holds, and what is left (sb41)

On 2026-12-16 a session filled, through the App Store Connect API, everything the API can set on version 1.0
(app 6834338651). Nothing was submitted. Each field can still be changed in App Store Connect.

**Filled:**
- **Release:** manual, so an approval doesn't publish the app. Copyright: 2026 Viraaj Randhawa.
- **Listing:** description, keywords, promotional text, support URL and marketing URL ([listing-copy.md](listing-copy.md)).
- **App information:** subtitle, privacy policy URL, and categories Lifestyle / Social Networking.
- **Content rights:** uses third-party content (the OpenStreetMap tiles).
- **Age rating:** the answers in [data-declarations.md](data-declarations.md), with override 18+. The 2026 questionnaire also asks
  "Social media", which isn't in that doc; it is answered **Yes** (public comments, usernames, the pack board).
- **Pricing and availability:** free; India only, and no new territories.
- **App Review notes:** the text in listing-copy.md. They no longer claim Apple tokens are revoked, and they now
  mention choosing a username.

**Left, in this order:**
1. **The privacy policy and App Privacy no longer match the build.** The policy at /privacy says "contains no analytics,
   crash-reporting or advertising software" and doesn't mention usernames, but the next build sends crash reports
   (`app_errors`). The policy needs an update and a site deploy. Then **App Privacy** gets the seven types in
   data-declarations.md plus **Diagnostics → Crash Data**, linked to the user when signed in, no tracking,
   App Functionality only. The policy update and the data-declarations.md change come from a session, with the
   owner's OK on the policy text.
2. **Apple token revocation (5.1.1(v)).** Berry's `POST /v1/account/apple-revoke` exists (#127). Since sb41's PR, the app
   calls it before `delete_my_account` for an Apple account. What's still missing is the key on berry: the revoke answers
   "not configured" until the owner does step 3 below.
3. **Screenshots: 3 to 10 at 6.9".** None are uploaded. The owner takes them on the coming TestFlight build; a session
   sizes and uploads them through the API.
4. **App Review Information:** the owner's name, phone and email, plus a demo account (a confirmed email and password
   account on Supabase). That data is personal, and the account is the owner's call. The notes refer to the demo account.
5. **Build:** the coming TestFlight build with `env=dev, backend=supabase`. `env=prod` still points the AI at the
   Cloud Run service that closed, so scans would fail. Once the build is processed, a session attaches it.
6. **App Privacy** (item 1) can only be answered in the App Store Connect web UI; the API has no endpoint for it.
7. **Add for Review → Submit:** only after the owner says yes.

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
| Sign-in required (5.1.1(v)) | ✅ | Browsing works signed out; only writing and scanning ask for an account ([ADR-0051](../../02-architecture/decisions/ADR-0051-signed-out-read-only.md)). Demo account still given |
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
2. **App Store Connect → Snoutbook**: paste the Apple section of [listing-copy.md](listing-copy.md) (version page and App Information), answer **App Privacy** from [data-declarations.md](data-declarations.md) (seven data types, no tracking), answer **Age Ratings** and set the 18+ override, set **Pricing** to free and **Availability** to India. Fill **App Review Information**: your name, phone and email, "Sign-in required" with the demo account, and the notes from listing-copy.md.
3. **Sign in with Apple key on berry** (account deletion revokes the Apple tokens, guideline 5.1.1(v)).
   - First check the push key, which berry already has. Go to developer.apple.com → Certificates, Identifiers &
     Profiles → **Keys**, and open the key used for push notifications. If its services list shows **Sign in with
     Apple**, it also works for the revoke. Tell a session its Key ID; nothing needs downloading. The session links
     `apple-signin.p8` to `apns.p8` in berry's secrets folder, sets `SNOUTBOOK_APPLE_SIGNIN_KEY_ID` and recreates `snoutbook-ai`. Apple's endpoints answer a
     test call the same way with any key, so only the portal can tell.
   - Otherwise make a key: **Keys → +**. Name it `Snoutbook Sign in with Apple`, tick **Sign in with Apple**, then
     **Configure** → Primary App ID **com.snoutbook.app** → Save → Continue → **Register** → **Download**. Apple lets
     you download it only once. Note the **Key ID** shown on that page.
   - Put the `.p8` on berry as `/srv/appdata/snoutbook-ai/supabase/apple-signin.p8`, owner `vortex`, mode `600`:
     `install -m 600 AuthKey_XXXX.p8 /srv/appdata/snoutbook-ai/supabase/apple-signin.p8`. Then add
     `SNOUTBOOK_APPLE_SIGNIN_KEY_ID=<Key ID>` to `/srv/docker/.env`, or give the Key ID to a session, which adds it and
     recreates `snoutbook-ai`. The Team ID is already set. Never paste the key into a chat.
   - Check: delete a throwaway Apple account on the TestFlight build. `berry logs snoutbook-ai | grep "apple revoke"`
     shows `revoked: true`.

4. **Screenshots**: on the TestFlight build, take the eight shots listed in listing-copy.md and send them in the chat. A session sizes them and gives back the upload set.
5. **Say yes to the App Store build.** A session then runs **iOS TestFlight** with the chosen `env` and `upload: on`.
6. **Check that build on your phone** (about 10 minutes): Sign in with Apple, a scan, adding a dog, and deleting a throwaway account.
7. **Say yes to submit.** Then in App Store Connect: pick the build on the 1.0 page and press **Add for Review → Submit**. Review usually takes one to three days.

## Waits on the owner's yes

- Build for TestFlight with the release `env` (step 5).
- Submit for review in App Store Connect (step 7).

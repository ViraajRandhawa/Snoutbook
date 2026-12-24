# Play Store Runbook — Android, first submission

> **Purpose:** The ordered sequence that takes Snoutbook from this repo to a live Google Play listing — every console step, every command, and the specific rejections this app is exposed to.
> **Class:** Stable (procedure) · **Status:** Active
> **Up:** [Store Submission Pack](README.md) · **Related:** [App Store Runbook](app-store-runbook.md) (the iOS twin) · [Owner Tasks](owner-tasks.md) (the *human* steps) · [Release Signing](release-signing.md) (the *keys*) · [Listing Copy](listing-copy.md) (the *words*) · [Data Declarations](data-declarations.md) (the *forms*) · [site/](site/README.md) (the *URLs Play requires*)

This is the **how**. What to paste into each field lives in [listing-copy.md](listing-copy.md) and [data-declarations.md](data-declarations.md); this document says *when* to open them, never repeats them.

First written 2026-08-01 on the Windows box. Rewritten for Supabase on 2026-12-18 (sb41): builds now come from CI (`android-release.yml`), and Google sign-in no longer goes through Firebase. The console steps need your browser.

## Next time you say "let's publish the Android app"

A session picks up here.

| If this is true | Do |
|---|---|
| Play Console shows **"Closed testing required"** on the dashboard | Phase 3 → 4 → 5. Start the 14-day clock *today*; everything else can proceed beside it |
| Play Console has no such banner (org account) | Phase 3 → 4 → 6. Internal testing, then straight to production |
| The Android release run stops at "Upload key" | The `ANDROID_UPLOAD_*` repo secrets are missing ([release-signing.md](release-signing.md)) |
| The three site URLs 404 | Phase 2. Play blocks the Data Safety form without them |

---

## Where the project actually stands

Measured on 2026-12-18 from the code and the CI run of 2026-12-17 on `main` ("build + Play checks"):

| | |
|---|---|
| Account | Personal Play Console account, verified. The closed test rule applies (Phase 0.1) |
| Package | `com.snoutbook.app` (PR #205; it was `com.pawid.pawid`, never uploaded). Permanent from the first upload |
| Build | CI: Actions → **Android release** → Run workflow (`env` dev, `backend` supabase). It builds the AAB and APK, signs them with the upload key from repo secrets, and fails on a wrong package, a targetSdk below 36, a banned permission, 16 KB alignment or a debug signature |
| Upload key | `CN=Snoutbook upload key`, SHA-1 `70:F3:0F:FA:22:E9:F5:38:D1:59:E0:78:59:76:65:25:15:B2:11:67`. Where it lives and its backups: [release-signing.md](release-signing.md) |
| Backend | Supabase (Mumbai). Scans go to the recognition server on berry, with Modal as the fallback (ADR-0053). Firebase is only read, to claim an old account, until it is deleted |
| SDK levels | `minSdk` 23 or Flutter's, whichever is higher; `targetSdk 36` |
| Permissions (merged) | `ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION` (the dog's map pin), `CAMERA`, `POST_NOTIFICATIONS`, `INTERNET`, network and Wi-Fi state, legacy storage, biometric (`flutter_secure_storage`), `WAKE_LOCK` and `c2dm.RECEIVE` (the linked Firebase messaging library; Android has no push yet, ADR-0049). No `RECORD_AUDIO`, no background location, no `READ_MEDIA_*`, no `AD_ID` |
| Google sign-in | Native Google sheet, then Supabase. On Android it needs an Android OAuth client for `com.snoutbook.app` in Google Cloud project `pawid-app-dev2`. **There is none yet.** Phase 5.3 makes it |
| Store graphics | Icon OK. Feature graphic and all 8 screenshots are stale ([listing-copy.md § Google Play graphics](listing-copy.md#google-play-graphics)) |
| Public site | <https://www.snoutbook.in>: `/privacy`, `/support`, `/delete-account`, `/android` (the waitlist) |

**The build is not what blocks you.** The console work, the screenshots and the two-week testing clock are.

### The Android smoke test, 2026-08-01

The app first ran on Android on 2026-08-01, on an emulator, on the Firebase backend. It launched, signed in and rendered. That run proves little about today's Supabase build. Sign-in, the camera, registration, scanning and account deletion are unproven on a real Android phone until Phase 6.1.

---

## Phase 0 — the long-lead item, today

### 0.1 Find out whether the 12-tester / 14-day rule applies to you · **only you can do this**

Google requires **personal** (individual) developer accounts created after November 2023 to run a **closed test with at least 12 testers who stay opted in for 14 continuous days** before they may apply for production access. Organisation accounts are exempt.

Open <https://play.google.com/console> → the dashboard states plainly whether closed testing is still required. **Vortex's account is personal, so expect it to apply.**

**This is the only step with a queue, so it goes first regardless of everything else.** Fourteen days is a floor, not an estimate: the clock only runs while 12 testers are simultaneously opted in, and it *restarts* if you drop below twelve. Recruit fifteen.

> If it applies, the practical order is: finish Phase 1–4 today, get the closed test live, recruit testers, and do the listing polish during the fortnight rather than before it.

### 0.2 The name and the package

[Q-002](../../07-tracking/open-questions.md) was answered on 2026-11-13: the app is **Snoutbook**. The package is `com.snoutbook.app`, the same as the iOS bundle id (PR #205, decision log 2026-12-18). It is **permanent from the first upload** and appears in the Play URL. Search the [Indian trademark registry](https://tmrsearch.ipindia.gov.in/tmrpublicsearch/) and Play for "Snoutbook" before the listing goes public.

### 0.3 Confirm the legal name on the Play account

Play publishes the developer's legal name on the listing, and the [privacy policy](https://www.snoutbook.in/privacy) names **Viraaj Randhawa** as the operator. **Confirmed by the owner on 2026-08-07** — the pages previously said *Navneet Randhawa*, inherited from the repo's git author, and were corrected before publishing. These two must agree; if the Play account ever changes name, fix the site pages first — see [site/README.md](site/README.md).

---

## Phase 1 — signing material · **done**

The upload key, where it lives, its backups and its fingerprints are in [release-signing.md](release-signing.md). CI signs with the copy in the repo secrets. Nothing to do here except:

### 1.1 Keep "Use Play App Signing" on at the first upload

Google then holds the *app signing* key, and the upload key becomes one Google can reset if it is lost. It is on by default for new apps: check it rather than assume it.

> ⚠️ **This breaks Google sign-in until Phase 5.3 is done.** Play re-signs the bundle with its own key, so every install from Play carries the **app signing key's** SHA-1, not the upload key's. Google only accepts a sign-in from an Android app whose package and SHA-1 match an Android OAuth client. Without that client, sign-in works nowhere on Android.

---

## Phase 2 — publish the three URLs Play requires

Play will not let you complete the Data Safety form without a live **data deletion URL**, and the listing requires a **privacy policy URL**. Both are live ([site/](site/README.md)).

Then open all three in a **private window**, signed out, on a phone:

- `https://www.snoutbook.in/support` — support
- `https://www.snoutbook.in/privacy` — privacy policy
- `https://www.snoutbook.in/delete-account` — data deletion

**A 404 is a rejection**, and both consoles fetch these anonymously — "works for me" usually means "works while logged in".

---

## Phase 3 — create the app record

Play Console → **Create app**.

| Field | Value |
|---|---|
| App name | `Snoutbook` (≤ 30 chars — [listing-copy.md](listing-copy.md)) |
| Default language | English (United Kingdom) — the copy uses British spelling ("recognise", "neighbourhood") |
| App or game | App |
| Free or paid | **Free** — this cannot be changed to paid later |
| Declarations | Developer Program Policies ✓, US export laws ✓ |

Then work the **Dashboard → "Set up your app"** checklist top to bottom. It gates the release.

---

## Phase 4 — the declarations

Every answer is in [data-declarations.md § Google Play: App content](data-declarations.md#google-play-app-content-in-console-order), in the order the console lists them: privacy policy, app access, ads, content rating, target audience, data safety, government apps, financial features, health apps, news apps, advertising ID. Paste from there; don't improvise. Reviewers compare the declarations, the [privacy policy](https://www.snoutbook.in/privacy) and the app, and a mismatch is a rejection.

The one value not in the repo is the demo account for App access (§ 2). General creates it and gives you the email and password.

**Location permissions (new):** every app with `ACCESS_FINE_LOCATION` must fill in this form, mandatory from **2027-01-27** ([policy](https://support.google.com/googleplay/android-developer/answer/17033915?hl=en), read 2026-12-24). Answers: [data-declarations.md § Other forms](data-declarations.md#other-forms-the-console-may-show).

### 4.1 Store listing

Play Console → **Grow users → Store presence → Main store listing**. Text: [listing-copy.md § Google Play](listing-copy.md#google-play) (name, short description, full description, category, contact email, website). Graphics and which of them are stale: [listing-copy.md § Google Play graphics](listing-copy.md#google-play-graphics). Play needs the icon, the feature graphic and at least 2 phone screenshots before it publishes even a closed test.

---

## Phase 5 — build, upload, and the fingerprint that breaks sign-in

### 5.1 Build the signed bundle

GitHub → Actions → **Android release** → **Run workflow** on `main`: `env` **dev**, `backend` **supabase**. The public test builds run on dev, as on iOS. It waits for your approval first (the `release` environment). When it is green, download the artifact `snoutbook-android-dev-<build>-upload-signed` the same day (it is deleted after a day) and take `app-release.aab` from it.

The run's summary prints the package, version, permissions and signer. CI fails the run on a wrong package, a targetSdk below 36, a banned permission, 16 KB alignment or a debug signature.

### 5.2 Check the signer before uploading

**Expect `upload-signed` in the artifact name and `AAB signer: CN=Snoutbook upload key` in the log.** `debug-signed` means the repo secrets were missing for that run, and Play refuses it. To check by hand: [release-signing.md](release-signing.md).

### 5.3 🔴 After the first upload, give Google sign-in Play's app-signing SHA-1

**Do this before you tell any tester to install.** What testers install is signed by Play's key. Google sign-in on Android only works when an **Android OAuth client** in the same Google Cloud project as the app's web client (`pawid-app-dev2`) has the app's package and the SHA-1 of the key that signed the install. Without it, "Continue with Google" fails on every Play install, and it looks like a bug in the app. Email sign-in is not affected.

1. **Play Console** → Snoutbook → **Protected with Play** → **Play Store distribution** → **Go to Play app signing**. Under **App signing key**, copy **every SHA-1** (not the one under "Upload key certificate"). New apps get Google's hybrid signing, which can have three keys: two for newer Android versions and one for Android 16 and older. [Google says to register all of them](https://support.google.com/googleplay/android-developer/answer/9842756?hl=en) (read 2026-12-24). With only one, sign-in works on some phones and fails on others.
2. **Google Cloud console**: open <https://console.cloud.google.com/apis/credentials?project=pawid-app-dev2>, signed in with the Google account that owns the project.
3. **+ Create credentials → OAuth client ID**.
4. **Application type: Android**. Fill in:
   - Name: `Snoutbook Android (Play)`
   - Package name: `com.snoutbook.app`
   - SHA-1 certificate fingerprint: the SHA-1 from step 1
5. **Create**, then repeat steps 3 and 4 for each other SHA-1 from step 1 (each Android client takes one). There's nothing to download, and nothing to change in the app or in Supabase. The app sends the **web** client id as the token's audience (`backend.dart`), and Supabase already accepts it. The Android client only tells Google that this package and key are allowed.
6. Optional, for an APK installed straight from a CI artifact (not from Play): repeat steps 3 to 5 with the name `Snoutbook Android (upload key)` and the upload key's SHA-1 `70:F3:0F:FA:22:E9:F5:38:D1:59:E0:78:59:76:65:25:15:B2:11:67`. Each Android client takes one SHA-1.
7. Check: **Google Auth Platform → Audience** (older consoles: **OAuth consent screen**) must say publishing status **In production**. If it says *Testing*, only the listed test users can sign in.

Then sign in with Google **on a phone that installed from Play** (internal testing is enough). A sideloaded build carries the upload key and proves nothing about the Play key.

> ⚠️ **Don't delete the Google Cloud project `pawid-app-dev2` when Firebase is deleted (January 2027).** Google sign-in's web, iOS and Android clients live in it. Delete Firebase's data and apps only, or move the clients first.

---

## Phase 6 — testing tracks, in order

Never upload straight to production. Play's tracks promote in order, and a bundle promoted between them is the same artifact — no rebuild.

### 6.1 Internal testing — first, always

Up to 100 testers, available in minutes, no review wait.

The only Android run so far was an emulator on the Firebase backend (above). On a real phone, everything below is unproven.

Before promoting further, on a real Android device installed from the internal track:

- [ ] "Continue with Google" (**this is the Phase 5.3 check**: it fails here if the Android OAuth client is missing)
- [ ] Create an account with email and password, confirm the email, confirm 18+, pick a username
- [ ] "Look around first": the map and dog pages work signed out
- [ ] Add a dog end to end: camera, photos, name, area, map pin
- [ ] Scan a dog and pick one from the result
- [ ] Post a comment on a dog's page; report one; block its author
- [ ] Decline the location permission, and choose "approximate": the app still works, and says it can't place a street pin
- [ ] Delete the account ([F014-T4](../../05-planning/features/F-014-account-management.md), never yet run against a live account) and confirm the dog reads "Registered by a neighbor"

### 6.2 Closed testing — the 14-day clock

If Phase 0.1 said it applies: create a closed track, add **12+ testers** by email or Google Group, and keep them opted in for **14 continuous days**. Dropping below twelve restarts it. Only then does Play show "Apply for production access".

The tester guide already written for the iOS beta applies almost unchanged — see the [devlog](../../07-tracking/devlog/) for where it lives.

#### Testers from the waitlist (snoutbook.in/android)

People join at <https://snoutbook.in/android> (`/beta` redirects there; add `?src=ig` to the Instagram link to count where they came from). They give the Google account on their phone and tick 18+ and consent to beta emails. The list is `public.android_waitlist` (migration `20261217100000_android_waitlist.sql`). Only service_role can read it. Each sign-up adds a `waitlist` event to `ops_alerts`, without the address, so the daily count shows in `ops_digest_24h`.

**Export for Play Console** (Testing → Closed testing → Testers → Create email list → Upload CSV, one address per line, no header). On berry, General runs:

```bash
(umask 077; docker exec snoutbook-ai python -m app.admin.supa.welcome export-waitlist > /srv/backups/tmp-test/snoutbook/play-testers.csv)
```

It writes every address on the list, oldest first, and prints only the count. It refuses to print addresses to a terminal, so don't add `-t` to `docker exec`: with `-t` it refuses even with the redirect. It also marks each address as exported, and only exported addresses can be invited, because Play admits only the addresses on its list. The file is readable only by its owner and stays on berry. The offsite backup copies only the `berry-*` archives.

Vortex copies the file to the computer he uses for Play Console (`scp berry:/srv/backups/tmp-test/snoutbook/play-testers.csv .`) and uploads it. Then he deletes his copy, and General deletes the one on berry (`rm /srv/backups/tmp-test/snoutbook/play-testers.csv`). Export and upload again whenever new people have joined: each upload has the whole list.

**Then email everyone the opt-in link.** Play Console doesn't email the testers on an email list. A tester joins only through the opt-in link (Closed testing → Testers → "Join on Android" / "Copy link"), which is `https://play.google.com/apps/testing/com.snoutbook.app`. The confirmation email and the page at /android promise that Snoutbook emails this link. Once the first CSV is uploaded:

1. General sets the link and turns the invite on ([supabase-cutover.md](../supabase-cutover.md#branded-emails-and-the-welcome-email)): `SNOUTBOOK_PLAY_OPTIN_URL` and `SNOUTBOOK_PLAY_INVITES=true`.
2. `docker exec snoutbook-ai python -m app.admin.supa.welcome invite-waitlist` shows how many exported addresses would be invited, and how many aren't in a CSV yet.
3. After Vortex confirms that the latest export is uploaded, General adds `--send`, and the service sends the invites. `--send` invites every exported address, so don't export again between the upload and `--send`: the new file's addresses would be invited before they are on Play's list. Nothing invites anyone by itself: the export can't tell whether the file reached Play, and an invite sent before the upload leads to a refusal on Play and can't be sent again. Someone who joins later is invited after the next export, upload and `--send`.

The invite says: open it on your Android phone, tap "Become a tester", install from Play with the same Google account, keep it 14 days. It goes out under the same daily limit as the other emails (80 a day), so a list of hundreds takes days. `status` shows the queues.

**Count by source:** `select coalesce(source, 'direct'), count(*) from public.android_waitlist group by 1;`

**When the app is on the Play Store** (or at six months, whichever comes first; the Privacy Policy promises this), empty the list and stop the job:

```sql
truncate public.android_waitlist, public.android_waitlist_tries, public.waitlist_emails, public.waitlist_invites;
select cron.unschedule('snoutbook-purge-android-waitlist');
```

Until then `job_purge_android_waitlist` deletes rows older than six months every night.

### 6.3 Production

Apply for production access, then roll out. **Start at a staged rollout (20%)**, not 100% — a staged rollout can be halted; a full one can only be superseded by a new version, and `versionCode` can never be reused.

---

## What this app is specifically exposed to

Ordered by how likely it is to actually happen here.

1. **Google sign-in failing for every Play tester**: Phase 5.3. The most likely failure in this list, because a sideloaded build can pass while every Play install fails.
2. **Account deletion** (Play "Data deletion" policy). Both the in-app route and the URL are required; both now exist, but [F014-T4](../../05-planning/features/F-014-account-management.md) is open and **the flow has never run against a live account**. This project has twice declared something done from code review and been wrong.
3. **A Data Safety answer that contradicts the app.** The declarations were rechecked against the code and the live policy on 2026-12-18. Keep the declarations, the policy and the app in step.
4. **Permissions with no visible justification.** Fine location is declared and used for the dog's map pin. `RECORD_AUDIO`, background location and `READ_MEDIA_*` are absent, and `android-release.yml` fails the build if a plugin bump brings one back.
5. **Over-claiming in the listing.** Recognition on real Indian street dogs is **not yet validated** — `field-v1` does not exist and [R-004](../../07-tracking/risks.md) is unresolved. The copy in [listing-copy.md](listing-copy.md) is written to promise only that the app *tries* and shows how sure it is. Do not "improve" it by adding confidence it has not earned.
6. **[BUG-032](../../07-tracking/bugs.md) ships open by owner decision** — a scan card once named a dog the service never ranked (once in 16, mechanism not established). Recorded as an accepted-at-launch risk, not an oversight.

---

## The honest paragraph

[Roadmap](../../05-planning/roadmap.md) puts store work in **M5**; the project is at **M1 of 6**. M2's kill-or-commit AI gate has not been passed, and the app has never been device-tested on Android at all. None of that blocks *internal and closed testing*, which is the fastest honest way to answer [R-004](../../07-tracking/risks.md) — real dogs, real phones, real streets. It is the **production** rollout in Phase 6.3 that this argues against until the closed test has produced evidence.

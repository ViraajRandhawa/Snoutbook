# Play Store Runbook — Android, first submission

> **Purpose:** The ordered sequence that takes Snoutbook from this repo to a live Google Play listing — every console step, every command, and the specific rejections this app is exposed to.
> **Class:** Stable (procedure) · **Status:** Active
> **Up:** [Store Submission Pack](README.md) · **Related:** [App Store Runbook](app-store-runbook.md) (the iOS twin) · [Owner Tasks](owner-tasks.md) (the *human* steps) · [Release Signing](release-signing.md) (the *keys*) · [Listing Copy](listing-copy.md) (the *words*) · [Data Declarations](data-declarations.md) (the *forms*) · [site/](site/README.md) (the *URLs Play requires*)

This is the **how**. What to paste into each field lives in [listing-copy.md](listing-copy.md) and [data-declarations.md](data-declarations.md); this document says *when* to open them, never repeats them.

Written 2026-08-01 on the Windows box, which is now the **only** machine that can build Android — the Mac is gone ([devlog](../../07-tracking/devlog/)). Everything below was verified here, today, except the console steps, which need your browser.

## Next time you say "let's publish the Android app"

A session picks up here.

| If this is true | Do |
|---|---|
| Play Console shows **"Closed testing required"** on the dashboard | Phase 3 → 4 → 5. Start the 14-day clock *today*; everything else can proceed beside it |
| Play Console has no such banner (org account) | Phase 3 → 4 → 6. Internal testing, then straight to production |
| `app/android/key.properties` is missing | Stop. Phase 1 — no signed build is possible, and the keystore is **not** in the repo |
| The three site URLs 404 | Phase 2. Play blocks the Data Safety form without them |

---

## Where the project actually stands

Green, measured on 2026-08-01 on this machine, not remembered:

| | |
|---|---|
| Upload keystore | **Regenerated** — `~/.pawid-keys/pawid-upload.jks`, RSA 4096, PKCS12, alias `pawid-upload`, valid to 2053 |
| Signed bundle | `app-release.aab`, **58.6 MB**, verified `CN=PawID` (not `CN=Android Debug`) |
| Package | `com.pawid.pawid`, versionCode 1, versionName 1.0.0 |
| SDK levels | `minSdk 24`, `targetSdk 36` — above Play's current floor |
| Permissions | `ACCESS_COARSE_LOCATION`, `CAMERA`, `INTERNET`, `ACCESS_NETWORK_STATE`, storage (legacy). **No** fine location, **no** `RECORD_AUDIO`, **no** background location |
| Firebase SHAs | New upload-key SHA-1 + SHA-256 registered on `pawid-app-prod2` |
| Store graphics | 512 icon, 1024 × 500 feature graphic, 8 screenshots at **1434 × 2868 (2:1)** — `assets/play/` |
| Public site | Live at <https://www.snoutbook.in> — [site/](site/README.md) |
| Android toolchain | `flutter doctor` Android section green; cmdline-tools installed and licences accepted 2026-08-01 |
| Gates | app **128/128** tests, `analyze lib test integration_test test_driver` clean |
| Android smoke test | **Passed 2026-08-01** — first time this app has ever run on Android (below) |

**The build is not what blocks you.** The console work and the two-week testing clock are.

### The Android smoke test, 2026-08-01

Until this date **Snoutbook had never been run on an Android device or emulator** — [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md) made iOS the test platform and Windows only ever ran gates. A debug build (`ENV=dev`, so nothing touched prod) was installed on an `android-37` emulator and driven through:

| Checked | Result |
|---|---|
| App launches, no native crash | ✅ PID alive, no `FATAL`/`AndroidRuntime` in logcat |
| Firebase initialises | ✅ reached the auth screen, which is downstream of `Firebase.initializeApp` |
| Anonymous sign-in | ✅ signed in, home screen rendered |
| Firestore read + rules | ✅ Paw Pack Chats listed all 13 seeded rooms, no `permission-denied` |
| Layout / theme | ✅ renders correctly; no overflow, no stock Flutter iconography |

**Not covered, and still unproven on Android:** Google Sign-In (see below), camera capture, registration, scan, and account deletion. Those need runbook Phase 6.1 on a real device.

> **Google Sign-In has never worked on Android anywhere.** `firebase apps:android:sha:list` on **`pawid-app-dev2` returns no fingerprints at all** — so the debug key has never been registered, and Google sign-in cannot have succeeded on any Android build to date. On prod the *upload* key is now registered, but what testers install carries Play's app-signing key (Phase 5.3). Treat Google Sign-In as unverified on Android until it is tried on a Play-installed build.

---

## Phase 0 — the long-lead item, today

### 0.1 Find out whether the 12-tester / 14-day rule applies to you · **only you can do this**

Google requires **personal** (individual) developer accounts created after November 2023 to run a **closed test with at least 12 testers who stay opted in for 14 continuous days** before they may apply for production access. Organisation accounts are exempt.

Open <https://play.google.com/console> → the dashboard states plainly whether closed testing is still required.

**This is the only step with a queue, so it goes first regardless of everything else.** Fourteen days is a floor, not an estimate: the clock only runs while 12 testers are simultaneously opted in, and it *restarts* if you drop below twelve. Recruit fifteen.

> If it applies, the practical order is: finish Phase 1–4 today, get the closed test live, recruit testers, and do the listing polish during the fortnight rather than before it.

### 0.2 Answer Q-002 — is "Snoutbook" the name you are shipping?

[Q-002](../../07-tracking/open-questions.md) was answered on 2026-11-13: the app is **Snoutbook** ("PawID" was taken on the App Store). The package name stays `com.pawid.pawid`, which users never see and which is **permanent from the first upload**; the keystore carries `CN=PawID`. Search the [Indian trademark registry](https://tmrsearch.ipindia.gov.in/tmrpublicsearch/) and Play for "Snoutbook" before Phase 4.

### 0.3 Confirm the legal name on the Play account

Play publishes the developer's legal name on the listing, and the [privacy policy](https://www.snoutbook.in/privacy) names **Viraaj Randhawa** as the operator. **Confirmed by the owner on 2026-08-07** — the pages previously said *Navneet Randhawa*, inherited from the repo's git author, and were corrected before publishing. These two must agree; if the Play account ever changes name, fix the site pages first — see [site/README.md](site/README.md).

---

## Phase 1 — signing material · **done, but you must back it up**

The original keystore lived only on the Mac and went with it. A replacement was generated on this machine on 2026-08-01. **This was safe only because nothing had ever been uploaded to Play** — after the first upload the upload key is fixed, and losing it becomes a support ticket rather than a `keytool` command.

```
Keystore   C:\Users\Viraaj\.pawid-keys\pawid-upload.jks
Passwords  app/android/key.properties   (gitignored — verify with `git check-ignore`)
Alias      pawid-upload
SHA-1      33:2A:05:64:D5:D2:CF:14:AD:18:03:EB:96:8B:6F:A2:46:C4:0E:F6
SHA-256    5C:33:9E:3E:68:6D:39:CA:F8:67:04:98:72:8A:B5:57:FF:E4:73:3B:FE:0F:46:84:25:D2:43:BC:3F:2C:A2:A2
```

### 1.1 🔴 Back both files up now, before the first upload

Copy `pawid-upload.jks` **and** `key.properties` into a password manager (attach the file to an entry so the passwords travel with it). This has already been lost once on this project. Full reasoning: [release-signing.md](release-signing.md).

### 1.2 Tick "Use Play App Signing" at the first upload

Google then holds the *app signing* key and this file becomes only the *upload* key, which Google can reset if lost. That single checkbox converts an unrecoverable loss into a support ticket. It is on by default for new apps — confirm rather than assume.

> ⚠️ **The consequence nobody expects, and it breaks Google Sign-In.** Play App Signing means Google **re-signs** your bundle with a *different* key before shipping it. Every install from Play therefore carries the **app signing key's** SHA-1, not the upload key's — and Firebase only trusts fingerprints it has been told about. Google Sign-In will work perfectly in your local release build and fail for every Play tester until you fix it. See Phase 5.3.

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

Every answer is pre-written in [data-declarations.md](data-declarations.md), derived from what the code actually does. Do not improvise at the console — the three declarations (that file, the [privacy policy](https://www.snoutbook.in/privacy), and the app's actual behaviour) are compared by reviewers, and a mismatch is both a rejection and a trust problem.

| Console section | Where the answers are |
|---|---|
| App access | Reviewers need credentials — give them the demo account from [listing-copy.md](listing-copy.md) § App Review notes. **Every feature is behind sign-in**; without this it is rejected as broken |
| Ads | Contains no ads |
| Content rating | [data-declarations.md § content rating](data-declarations.md#content-rating-questionnaire). Expect Teen/PEGI 12 — **declare the chat rooms**; "no user interaction" is the most common cause of a post-launch rating dispute |
| Target audience | 13+. Not designed for children; do not opt into Families |
| Data safety | [data-declarations.md § Play Data Safety](data-declarations.md#google-play--data-safety-form). Deletion URL from Phase 2 |
| Government apps | No |
| Financial features | None |
| Health | No |
| Privacy policy | The Phase 2 URL |

> **One honest note for the Data Safety form.** The merged manifest carries a legacy unbounded `READ_EXTERNAL_STORAGE` (merged in by `image_picker`, ignored by the OS at `targetSdk 36`). It does not change any answer — "Photos" is already declared as collected — but if the console flags it, that is why.

### 4.1 Store listing

From [listing-copy.md](listing-copy.md) § Google Play. Assets are in `assets/play/`:

| Asset | File | Note |
|---|---|---|
| App icon | `play-icon-512.png` | 512 × 512, 32-bit PNG |
| Feature graphic | `feature-graphic-1024x500.png` | 1024 × 500, **mandatory** — Play blocks the listing without it |
| Phone screenshots | `assets/play/screenshots/*.png` | 8 shots, 1434 × 2868 |

> **Why the screenshots are 1434 wide and not 1320.** The originals are 6.9" iPhone captures at 1320 × 2868 — a 1:2.173 ratio, which Apple accepts and **Play rejects** (phone screenshots may be no taller than 2:1). `tools/make_play_assets.py` pads them onto a 1434 × 2868 cream canvas rather than cropping: every original pixel survives, and cropping 228 px would have cut either the status bar or the primary action. The cream matches the app's own background, so the pad is invisible.
>
> There is still **no scan-result screenshot**, deliberately — it needs a genuine scan, and staging a match card with an invented confidence is the over-claiming [Principle 5](../../01-product/product-principles.md) forbids. Capture it during the next real field test and add it as a ninth shot.

---

## Phase 5 — build, upload, and the fingerprint that breaks sign-in

### 5.1 Build the signed bundle

```powershell
$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
$env:PATH = "$env:JAVA_HOME\bin;" + $env:PATH
$env:ANDROID_HOME = "C:\Users\Viraaj\AppData\Local\Android\sdk"
cd C:\Users\Viraaj\Downloads\DogScanning\app
flutter build appbundle --release --dart-define=ENV=prod
```

`ENV=prod` selects the prod Firebase project **and** the prod AI service from one define ([app_env.dart](../../../app/lib/core/env/app_env.dart)). `AI_BASE_URL` is an override, not a requirement — passing neither used to produce a half-switched environment that wrote real data and then failed every scan ([BUG-033](../../07-tracking/bugs.md)).

Output: `app/build/app/outputs/bundle/release/app-release.aab`

> ⚠️ **Do not run `flutter test` while a bundle build is running.** Both contend on `.dart_tool/`, and the build dies with a bare *"Check your code and dependencies to fix the compilation error(s)"* and **no file or line** — on a tree where `flutter analyze` is clean and every test passes. Measured 2026-08-01: the identical command succeeded on retry with nothing changed. If a release build reports a compilation error it cannot name, re-run it alone before believing it.

> **A rebuild is not optional after *any* source change, and the artifact does not tell you.** The 18:22 bundle on 2026-08-01 had correct environment wiring and was still wrong: a fix landed at 18:36 and the bundle could not contain it. Before uploading, compare the `.aab`'s mtime against the newest file under `app/lib` — if the bundle is older, it is stale no matter how it was built.

### 5.2 Verify the signature before uploading — every time

A debug-signed upload is rejected outright, and the fallback in [build.gradle.kts](../../../app/android/app/build.gradle.kts) signs with the *debug* key whenever `key.properties` is absent. That fallback is deliberate (so `flutter run --release` works on a fresh clone) and it is exactly what would sneak past you.

```powershell
Add-Type -AssemblyName System.IO.Compression.FileSystem
$aab = "app\build\app\outputs\bundle\release\app-release.aab"
$zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $aab))
$e = $zip.Entries | Where-Object { $_.FullName -match '^META-INF/.*\.RSA$' } | Select-Object -First 1
[System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, "$env:TEMP\c.rsa", $true); $zip.Dispose()
keytool -printcert -file "$env:TEMP\c.rsa" | Select-String "Owner:|SHA1:"
```

**Expect `Owner: CN=PawID …`.** If it says `CN=Android Debug`, `key.properties` is missing — stop and fix Phase 1.

### 5.3 🔴 After the first upload, add Play's app-signing SHA-1 to Firebase

**Do this before you tell any tester to install.** Play App Signing re-signs the bundle, so what testers install is signed by Google's key, not yours. Firebase rejects the sign-in because it has never seen that fingerprint, and the failure looks like a bug in the app.

1. Play Console → **Test and release → Setup → App integrity → App signing** — copy the **SHA-1 of the app signing key** (not the upload key; both are on that page).
2. Register it:

```bash
firebase apps:android:sha:create 1:91690328901:android:df04f5886c60fbb5c4d42c <sha1-no-colons> --project pawid-app-prod2
```

> Pass the fingerprint **without colons**. The colon-separated form fails for SHA-1 with a misleading `Creating Android SHA certificate undefined…` error, while the same form works for SHA-256 — verified on 2026-08-01.

3. Add the SHA-256 from the same page too.
4. Verify: `firebase apps:android:sha:list <appId> --project pawid-app-prod2`

Then sign in with Google **on a device that installed from Play**, not from a local `flutter install`. The local build carries the upload key and will pass either way, which is exactly why it proves nothing.

---

## Phase 6 — testing tracks, in order

Never upload straight to production. Play's tracks promote in order, and a bundle promoted between them is the same artifact — no rebuild.

### 6.1 Internal testing — first, always

Up to 100 testers, available in minutes, no review wait.

An emulator smoke test passed on 2026-08-01 (above), so the app is known to launch, authenticate and read Firestore on Android. **An emulator is not a phone**: it has no real camera, no Play-installed signature, and no GPU quirks. Everything below the first two rows is still genuinely unproven.

Before promoting further, on a real Android device installed from the internal track:

- [ ] Sign in with Google (**this is the Phase 5.3 check** — it fails here if the SHA is missing)
- [ ] Sign in with email/password, and anonymously
- [ ] Register a dog end to end — camera, photos, name, area, completion
- [ ] Scan a dog and get a result card
- [ ] Open a Paw Pack room; post a message
- [ ] Decline the location permission and confirm everything still works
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

1. **Google Sign-In failing for every Play tester** — Phase 5.3. The single most likely failure in this list, because everything works locally right up until it doesn't.
2. **Account deletion** (Play "Data deletion" policy). Both the in-app route and the URL are required; both now exist, but [F014-T4](../../05-planning/features/F-014-account-management.md) is open and **the flow has never run against a live account**. This project has twice declared something done from code review and been wrong.
3. **A Data Safety answer that contradicts the app.** The declarations were derived from the code, and the scan-history claims were *removed* from the published policy because nothing writes the `scans` collection yet. Keep the three artifacts in step.
4. **Permissions with no visible justification.** `ACCESS_COARSE_LOCATION` is declared and used; there is no fine location and no `RECORD_AUDIO`. If a plugin bump reintroduces either, the merged-manifest check in [release-signing.md](release-signing.md) is what catches it.
5. **Over-claiming in the listing.** Recognition on real Indian street dogs is **not yet validated** — `field-v1` does not exist and [R-004](../../07-tracking/risks.md) is unresolved. The copy in [listing-copy.md](listing-copy.md) is written to promise only that the app *tries* and shows how sure it is. Do not "improve" it by adding confidence it has not earned.
6. **[BUG-032](../../07-tracking/bugs.md) ships open by owner decision** — a scan card once named a dog the service never ranked (once in 16, mechanism not established). Recorded as an accepted-at-launch risk, not an oversight.

---

## The honest paragraph

[Roadmap](../../05-planning/roadmap.md) puts store work in **M5**; the project is at **M1 of 6**. M2's kill-or-commit AI gate has not been passed, and the app has never been device-tested on Android at all. None of that blocks *internal and closed testing*, which is the fastest honest way to answer [R-004](../../07-tracking/risks.md) — real dogs, real phones, real streets. It is the **production** rollout in Phase 6.3 that this argues against until the closed test has produced evidence.

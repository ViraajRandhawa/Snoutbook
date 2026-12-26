# Data & Policy Declarations — both consoles

> **Purpose:** Every console questionnaire answered in advance, from what the code actually does — Play Data Safety, Apple Privacy Nutrition Labels, content ratings, permission justifications, export compliance.
> **Class:** Stable (published artifact) · **Status:** Draft — needs owner review
> **Up:** [Store Submission](README.md) · **Canonical facts:** [Security § privacy commitments](../../02-architecture/security.md#privacy-commitments) · [Privacy Policy](privacy-policy.md)

These three must agree exactly — reviewers compare them, and a mismatch is a rejection *and* a trust problem:
1. this file, 2. [privacy-policy.md](privacy-policy.md), 3. `app/ios/Runner/PrivacyInfo.xcprivacy`.

**If the app starts collecting something new, all three change in the same commit.**

---

## Google Play: App content, in console order

Play Console → Snoutbook → **Policy and programs → App content**. The sections below are in the order the console lists them. Answer each one, press **Save**, and go back to the list. Checked against the code and <https://www.snoutbook.in/privacy> on 2026-12-18 (sb41), for the Android build on Supabase with the package `com.snoutbook.app`.

### 1. Privacy policy

```
https://www.snoutbook.in/privacy
```

### 2. App access

Choose **All or some functionality in my app is restricted**, then **Add instructions**:

| Field | Value |
|---|---|
| Name | `Demo account` |
| Username | `[DEMO EMAIL]` (General creates the account and gives Vortex the email and password; neither goes in this repo) |
| Password | `[DEMO PASSWORD]` |
| Any other information required to access your app | the text below |
| No other information is required | leave unticked |

```
The app opens without an account. After a short intro you see the map. You
can open the map, dog pages, comments and the points board without signing
in. Scanning, adding a dog and commenting need an account.

To sign in: open the You tab, tap the gear (Settings), tap "Create an account
or sign in", then "I already have an account". Enter the demo email and
password and tap "Sign in". The demo account is already confirmed as 18 or
older and has a username.

To scan: tap Scan, then photograph a dog or choose a dog photo from the
gallery. The app shows up to six dogs that live near the phone, and you pick
one. All dogs so far are in India, so elsewhere you will see "No dogs on file
here". This is expected. "New dog" opens Add dog with the photo in it.

Location is optional. If you decline it, you can choose a spot on the map.

To delete the account: You tab, gear, "Delete my account".
```

### 3. Ads

**No, my app does not contain ads.** The app has no ad SDK and no `AD_ID` permission (merged manifest, CI run of 2026-12-17).

### 4. Content rating

**Start questionnaire**. Email: `support@snoutbook.in`. Category: the one for social apps and user-generated content ("Social networking, forums, blogs and UGC sharing" at the time of writing). Comments on dog pages and photos of dogs are content that users post and others read.

| Question (wording varies by category) | Answer |
|---|---|
| Violence, blood, fear, sexuality, nudity, crude humour, bad language, drugs, alcohol, tobacco | No to all |
| Gambling, simulated gambling, contests | No |
| Does the app let users interact or exchange content with each other? | **Yes**: public comments on dog pages, and dog photos |
| Does the app share the user's current physical location with other users? | **No**. The user's own position is never sent. A dog's map pin is a spot the user picks for the dog, not the user's position |
| Can users buy digital goods? | No |
| Unrestricted web access, a web browser or a search engine? | No |
| Is the app primarily a news or educational product? | No |
| Hate symbols (for example swastikas) | No |

> Answering "no interaction" because comments feel minor is the most common cause of a rating dispute after launch. Declare it.

The rating Play gives is the content rating, and it does not enforce an age limit. The 18+ limit is set in Target audience (5) and enforced by the app: every account confirms it is 18 or over before using it (privacy policy § 15).

### 5. Target audience and content

- **Target age groups:** tick **18 and over** only. The Terms of Service limit use to people aged 18 or over, and the app asks each account to confirm that (`age_confirmation_repository.dart`, decision log 2026-11-16).
- **Could your store listing unintentionally appeal to children?** (if asked): **No**. The listing is about community dogs, with no characters, games or cartoons aimed at children.
- Don't opt in to the Families programme or "Teacher Approved".

### 6. Data safety

Do this section last. It is the longest, and it checks the deletion URL.

**Data collection and security**

| Question | Answer |
|---|---|
| Does your app collect or share any of the required user data types? | **Yes** |
| Is all of the user data collected by your app encrypted in transit? | **Yes**. HTTPS to Supabase, to the recognition server on berry (through Cloudflare), to Modal (the fallback recognition server, ADR-0053) and to Resend |
| Which of the following methods of account creation does your app support? | **Username and password** (email and password) and **OAuth** (Google). Sign in with Apple is iOS only |
| Delete account URL | `https://www.snoutbook.in/delete-account` |
| Do you provide a way for users to request that some or all of their data is deleted, without requiring them to delete their account? | **Yes**. Users delete their own comments, map pins and profile photo in the app, and can ask for anything else at support@snoutbook.in (privacy policy § 13) |
| Independent security review | No |

**Data types.** "Shared" means given to a third party. Supabase, the recognition server on berry, Modal, Cloudflare and Resend are service providers that process data on Snoutbook's behalf, and Play does not count that as sharing. Nothing below is shared. For every type: **Is this data processed ephemerally? No**.

| Data type | Collected | Shared | Required or optional | Purposes | What it is |
|---|---|---|---|---|---|
| Location → **Approximate location** | Yes | No | Optional | App functionality | A dog's area, a cell about 5 km across, saved with the dog. A scan sends the same size of cell once, which is not stored (policy § 5) |
| Location → **Precise location** | Yes | No | Optional | App functionality | A dog's map pin, a cell about 38 × 19 m at a spot the user picks (policy § 6). The app asks for fine location to place it; the user's own position stays on the phone |
| Personal info → **Name** | Yes | No | Required | App functionality, Account management | Display name, shown on the user's dogs, comments and the pack board |
| Personal info → **Email address** | Yes | No | Required | Account management, Developer communications | Sign-in, plus account emails through Resend: confirmation, password reset and one welcome email |
| Personal info → **User IDs** | Yes | No | Required | App functionality, Account management | The account identifier and the @username |
| Photos and videos → **Photos** | Yes | No | Required | App functionality | Dog photos, the profile photo, and the dog part of a scan picture the user picks a dog for. Location data is removed on the phone before upload |
| App activity → **Other user-generated content** | Yes | No | Required | App functionality | Dog records (name, notes, place), comments and reports |
| App activity → **Other actions** | Yes | No | Optional | App functionality | Scan records and scan confirmations (which dog the user picked), and the pack board record of dogs met and added |
| App info and performance → **Crash logs** | Yes | No | Required | Analytics | Error reports for crashes, in `app_errors` (policy § 3, "Error reports"); a signed-in report holds the account identifier |
| App info and performance → **Diagnostics** | Yes | No | Required | Analytics | Error reports for failures the app caught; same table and rules |
| Device or other IDs → **Device or other IDs** | Yes | No | Required | Analytics; Fraud prevention, security, and compliance | A random code the app makes at install, put on error reports sent while no one is signed in. It changes on reinstall and is linked to no account |

> **Why "Analytics" for the error reports.** Play's own definition of Analytics includes "to monitor app health, to diagnose and fix bugs or crashes". The app has no analytics or tracking SDK, and the listing's "no analytics or tracking SDK" still holds: the reports carry no usage data. The install code also limits how many reports one install can send (policy § 3), hence the second purpose. The Apple labels file the same reports under App Functionality, which is Apple's category for crash data.

**Answer No (not collected) for everything else:** Personal info (address, phone number, race and ethnicity, political or religious beliefs, sexual orientation, other info), Financial info, Health and fitness, Messages (no private or group messages exist; the chat rooms were removed on 2026-11-13, and comments are public and declared above), Videos, Audio, Files and docs, Calendar, Contacts, App activity (app interactions, in-app search history, installed apps), Web browsing.

> **Not declared, and why.** Notification tokens: Android has no push in this build (ADR-0049), so none is sent. Age confirmation: a timestamp that the user confirmed being 18 or over, not a date of birth. The six-character code computed from the network address on signed-out error reports is keyed and replaced (policy § 3), and Play has no type for an IP-derived code beyond Device or other IDs, which is already declared. If the app starts collecting something new, this table, the privacy policy and the Apple labels change in the same commit.

**Location wording, if the reviewer asks:** a dog's area is a geohash-5 cell (about 5 km), saved with the dog and sent once with a scan, where it is used for ranking and then discarded. A dog's map pin is a geohash-8 cell (about 38 × 19 m) at a spot the user picks, which Play counts as precise. The user's own position and any location history are never stored.

### 7. Government apps

**No.**

### 8. Financial features

**My app doesn't provide any financial features.**

### 9. Health apps

**My app does not have any health features.** The DOs and DON'Ts on a dog's page, including the bite and anti-rabies advice, are general safety guidance with sources, not a health feature.

### 10. News apps

**No.**

### 11. Advertising ID

**No.** Nothing in the app uses it, and the merged manifest has no `com.google.android.gms.permission.AD_ID`.

### Other forms the console may show

- **Photo and video permissions:** shouldn't appear. The merged manifest has no `READ_MEDIA_IMAGES` or `READ_MEDIA_VIDEO`, and CI fails the build if either appears (`android-release.yml`). The gallery opens the system picker, which needs no permission. If the form does appear, the permission came back with a plugin bump: remove it, don't justify it.
- **Location permissions:** required for every app with `ACCESS_FINE_LOCATION`, mandatory from 2027-01-27 ([policy](https://support.google.com/googleplay/android-developer/answer/17033915?hl=en), read 2026-12-24). Tick *Location tagging by user* (a dog's pin) and *Search nearby* (a scan lists the nearest dogs first). Why approximate isn't enough: a pin is saved to a cell of about 38 × 19 m and the app refuses a fix worse than 100 m, while Android's approximate location is about 2 km wide; dogs a few hundred metres apart can't be put in order with it. Why not the location button: it is for apps that target API 37, and this one targets 36. **Moving to API 37 means moving to the button.** Background location is a separate form; the app doesn't ask for it, and CI fails the build on `ACCESS_BACKGROUND_LOCATION`.
- **Foreground service, exact alarm, full-screen intent:** not used.

---

## Apple — Privacy Nutrition Labels (App Store Connect → App Privacy)

**Does this app collect data?** → **Yes**
**Do you or your third-party partners use data for tracking?** → **No** (so no App Tracking Transparency prompt is required)

For every type below: **Linked to the user = Yes**, **Used for tracking = No**, **Purpose = App Functionality** only.

| Apple category | Type | Notes |
|---|---|---|
| Contact Info | Email Address | Sign-in and account emails |
| Contact Info | Name | Chosen display name |
| Identifiers | User ID | The account identifier and the @username |
| Identifiers | Device ID | The notification token, stored with the account while notifications are on (policy § 5.10), and the random install code on error reports sent while signed out. Added 2026-12-25 |
| Location | Coarse Location | geohash-5 (~5 km): a dog's area; the scan-time cell is discarded after ranking |
| Location | Precise Location | a dog's map pin, geohash-8 (~38 × 19 m), at a spot the user picks (ADR-0033, policy § 6.2). Added 2026-11-27 |
| User Content | Photos or Videos | Dog photos; EXIF stripped client-side |
| User Content | Other User Content | Comments on dog pages, reports, dog pages, "Is this the dog?" scan confirmations |
| Usage Data | Other Usage Data | Points: which dogs the user met or added, and when (policy § 8). Play has the same under App activity → Other actions. Added 2026-12-25 |
| Diagnostics | Crash Data | Error reports (`app_errors`) for crashes; linked because a signed-in report holds the account id. Added 2026-12-16 |
| Diagnostics | Other Diagnostic Data | Error reports for failures the app caught and logged; same table and rules. Added 2026-12-16 |

Do **not** declare: Purchases, Financial Info, Health & Fitness, Contacts, Browsing/Search History, Product Interaction, Advertising Data, Sensitive Info. (The @username is covered by Identifiers → User ID.)

This must match `app/ios/Runner/PrivacyInfo.xcprivacy`, which declares the same eleven types plus one required-reason API (`NSPrivacyAccessedAPICategoryUserDefaults`, reason `CA92.1`, for `shared_preferences`).

---

## Permission justifications

| Permission | Platform | Why | If denied |
|---|---|---|---|
| Camera | both | Photographing a dog is the app's core input, for registration and scanning | Photo-library picker still works; a designed explainer is shown |
| Photo library | both | Choosing an existing dog photo instead of taking one | Camera still works |
| Location | both | A dog's area (about 5 km) to tell look-alike dogs apart, and a dog's map pin (about 38 × 19 m) at a spot the user picks. On Android the app asks for fine location, which the pin needs; Android's "approximate" (about 2 km) can't place one | **Everything still works**; matching is slightly less precise, and with approximate only the app says it can't place a street pin |

iOS usage strings live in `app/ios/Runner/Info.plist` and are already written in plain language. Apple rejects vague ones ("this app needs location") — the current strings say what is stored and what is not, and should not be shortened.

**Android:** `ACCESS_COARSE_LOCATION` and `ACCESS_FINE_LOCATION` (the comment in `AndroidManifest.xml` says why), `CAMERA`, `POST_NOTIFICATIONS` (asked only after the person says yes in the app). No background location, no `RECORD_AUDIO` (stripped at merge), no `READ_MEDIA_*`: `android-release.yml` fails the build if any of those appear, and prints the merged list on every run.

---

## Content rating questionnaire

Play's questionnaire is [App content § 4](#4-content-rating) above. Apple's follows.

### Apple age rating (App Information → Age Ratings), 2026 questionnaire

Answer every content question **None / No**, except:

| Question | Answer | Why |
|---|---|---|
| User-generated content | **Yes** | Comments on dog pages |
| Messaging and chat | **No** | Comments are public notes on a dog's page; there are no private messages |
| Medical or treatment information | **Infrequent** | The DOs and DON'Ts and the bite / anti-rabies advice |
| Advertising, gambling, contests, unrestricted web access | **No** | |
| Parental controls / age assurance | **Yes, age assurance** | Every account confirms it is 18 or over before using the app (Terms of Service, eligibility clause; DPDP Act) |

Then set **Age Rating Override → 18+**. The questionnaire alone will land lower, and a store rating below the app's own 18+ gate would contradict the Terms.

> Answering "no user interaction" because comments feel minor is the single most common cause of a post-launch rating dispute. Chat exists; declare it.

---

## Export compliance

`ITSAppUsesNonExemptEncryption = false` is now set in `app/ios/Runner/Info.plist`. Snoutbook uses only standard HTTPS/TLS, which is exempt. This stops App Store Connect asking on every upload. If Snoutbook ever ships its own cryptography, this must be revisited.

---

## Play policy items that are not questionnaires

- **Account deletion (Play "Data deletion" policy):** apps with accounts must offer deletion in the app **and** at a web URL. Both exist: You → Settings → Delete my account ([F-014](../../05-planning/features/F-014-account-management.md)), and <https://www.snoutbook.in/delete-account>.
- **User-generated content policy:** Play wants terms that forbid objectionable content, a way to report it and a way to block users. All three exist: the Terms of Service, reporting a comment, dog or profile photo, and blocking a user (press and hold a comment). Words on a blocklist are refused before posting, and reports reach the moderation inbox (privacy policy § 9).
- **Target API level:** `targetSdk 36`. `android-release.yml` fails any build below it. Play raises the floor every August.
- **App signing:** enrol in Play App Signing at the first upload, then give Google sign-in Play's app-signing SHA-1, or Google sign-in fails for every tester ([runbook Phase 5.3](play-store-runbook.md#53--after-the-first-upload-give-google-sign-in-plays-app-signing-sha-1)).

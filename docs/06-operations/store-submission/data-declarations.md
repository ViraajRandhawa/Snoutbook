# Data & Policy Declarations — both consoles

> **Purpose:** Every console questionnaire answered in advance, from what the code actually does — Play Data Safety, Apple Privacy Nutrition Labels, content ratings, permission justifications, export compliance.
> **Class:** Stable (published artifact) · **Status:** Draft — needs owner review
> **Up:** [Store Submission](README.md) · **Canonical facts:** [Security § privacy commitments](../../02-architecture/security.md#privacy-commitments) · [Privacy Policy](privacy-policy.md)

These three must agree exactly — reviewers compare them, and a mismatch is a rejection *and* a trust problem:
1. this file, 2. [privacy-policy.md](privacy-policy.md), 3. `app/ios/Runner/PrivacyInfo.xcprivacy`.

**If the app starts collecting something new, all three change in the same commit.**

---

## Google Play — Data Safety form

**Does your app collect or share any of the required user data types?** → **Yes**
**Is all data encrypted in transit?** → **Yes** (HTTPS/TLS to Firebase and Cloud Run)
**Do you provide a way for users to request that their data be deleted?** → **Yes** — in-app *and* a URL
**Data deletion URL** → `https://<user>.github.io/pawid-site/delete-account.html` — written at [site/delete-account.html](site/delete-account.html), **not yet published** ([owner task 9](owner-tasks.md)). *(Play requires a web URL even when in-app deletion exists.)*
**Has your app committed to the Play Families policy?** → No (not directed at children)
**Independent security review?** → No

### Data types — collected / shared / purpose

"Shared" means transferred to a third party. Google Firebase and Google Cloud are **service providers processing on our behalf**, which Play does *not* count as sharing. Nothing below is shared.

| Data type | Collected | Shared | Optional? | Purpose | Linked to user |
|---|---|---|---|---|---|
| **Personal info → Email address** | Yes | No | Required | Account management | Yes |
| **Personal info → Name** (display name) | Yes | No | Required | Account management, App functionality | Yes |
| **Personal info → User IDs** | Yes | No | Required | Account management, App functionality | Yes |
| **Location → Approximate location** (a dog's 5 km area; map pins at ~150 m for street dogs, ~1.2 km for pets) | Yes | No | **Optional** | App functionality | Yes |
| **Photos and videos → Photos** | Yes | No | Required | App functionality | Yes |
| **App activity → Other user-generated content** (dog profiles, comments, map pins) | Yes | No | Required | App functionality | Yes |

> **Scan records were removed from that last row on 2026-08-01, because they do not exist.** Nothing writes the `scans` collection — the only reference in the app is the *deletion* path reading it (`account_deletion_repository.dart:100`), and F-011-T7 is open. Declaring data we do not collect is as much a mismatch as omitting data we do. **When F-011-T7 lands, this row, [privacy-policy.md](privacy-policy.md) and [site/privacy.html](site/privacy.html) all change in the same commit.**

**Explicitly NOT collected** — answer "No" to all of these: precise location, financial info, health/fitness, contacts, calendar, SMS/call logs, browsing history, search history, installed apps, device or advertising IDs, crash logs, diagnostics, product interaction analytics.

> The app integrates **no** analytics, crash-reporting, or advertising SDK. Do not tick "Crash logs" or "Diagnostics" out of caution — they would be untrue. If Crashlytics or Analytics is ever added, this table changes first.

**Location wording, if the reviewer asks:** approximate location is captured as a geohash-5 cell (≈5 km) at registration and per scan. The scan-time value is used for ranking and discarded, never stored. A map pin (once the map ships) stores only a geohash-7 cell (~150 m) for a street dog or geohash-6 (~1.2 × 0.6 km) for a pet, computed on the phone; pins expire (street, 28 days) or are deleted when turned off. The live "you are here" dot never leaves the phone. No location history exists for any user. *(2026-11-16: the old "Messages → Other in-app messages" row was for Paw Pack chat, which is gone; comments are public posts and sit under user-generated content.)*

---

## Apple — Privacy Nutrition Labels (App Store Connect → App Privacy)

**Does this app collect data?** → **Yes**
**Do you or your third-party partners use data for tracking?** → **No** (so no App Tracking Transparency prompt is required)

For every type below: **Linked to the user = Yes**, **Used for tracking = No**, **Purpose = App Functionality** only.

| Apple category | Type | Notes |
|---|---|---|
| Contact Info | Email Address | Firebase Auth; with Sign in with Apple it may be a private relay address |
| Contact Info | Name | Chosen display name |
| Identifiers | User ID | Firebase UID |
| Location | Coarse Location | geohash-5 (~5 km); scan-time value discarded after ranking. Map pins geohash-7 (~150 m) / geohash-6. Apple's line: precise = three or more decimal places of lat/long (~111 m), so geohash-7 is still coarse. **Never go finer** |
| User Content | Photos or Videos | Dog photos; EXIF stripped client-side |
| User Content | Other User Content | Comments, dog profiles, map pins (no scan records are stored) |

Do **not** declare: Precise Location, Purchases, Financial Info, Health & Fitness, Contacts, Browsing/Search History, Usage Data, Diagnostics, Advertising Data, Sensitive Info.

This must match `app/ios/Runner/PrivacyInfo.xcprivacy`, which declares the same six types plus one required-reason API (`NSPrivacyAccessedAPICategoryUserDefaults`, reason `CA92.1`, for `shared_preferences`).

---

## Permission justifications

| Permission | Platform | Why | If denied |
|---|---|---|---|
| Camera | both | Photographing a dog is the app's core input, for registration and scanning | Photo-library picker still works; a designed explainer is shown |
| Photo library | both | Choosing an existing dog photo instead of taking one | Camera still works |
| Approximate location | both | Distinguishing look-alike dogs across neighbourhoods; placing a dog's rough map pin; centring the map | **Everything still works**; matching is slightly less precise and the map does not centre on you |

iOS usage strings live in `app/ios/Runner/Info.plist` and are already written in plain language. Apple rejects vague ones ("this app needs location") — the current strings say what is stored and what is not, and should not be shortened.

**Android:** `ACCESS_COARSE_LOCATION` only. `ACCESS_FINE_LOCATION` must **not** be requested — it would contradict every declaration above. Verify with `aapt dump permissions` on the built AAB before uploading.

---

## Content rating questionnaire

Answer honestly; the answers below reflect the app as built.

| Question | Answer |
|---|---|
| Violence, sexual content, profanity, drugs, gambling | No to all |
| **Does the app allow users to interact or exchange content?** | **Yes** — comments on dog profiles |
| Can users share their location with other users? | **Yes, approximately** — a dog's rough area and its map pin (≈150 m for a street dog) are visible to other users. A pin implies roughly where its registrant stood when placing it. No live location is ever shared |
| Does the app allow purchase of digital goods? | No |
| Is there user-generated content that is not moderated? | Moderated: an on-device word filter blocks slurs and obvious abuse before posting; report + block + maintainer triage do the rest. The filter is a speed bump, so answer as "user content with reporting", not "fully moderated" |

Expected outcomes: **Play — Teen/PEGI 12** (user interaction + UGC push it above Everyone); **Apple — 13+ or higher** (Apple's tiers are now 4+/9+/13+/16+/18+; 12+ no longer exists). If the 18+ rule in the [terms](terms-of-use.md) stays, see [launch-compliance](launch-compliance.md) rows 9 and 21.

> Answering "no user interaction" because comments feel minor is the single most common cause of a post-launch rating dispute. Chat exists; declare it.

---

## Export compliance

`ITSAppUsesNonExemptEncryption = false` is now set in `app/ios/Runner/Info.plist`. Snoutbook uses only standard HTTPS/TLS, which is exempt. This stops App Store Connect asking on every upload. If Snoutbook ever ships its own cryptography, this must be revisited.

---

## Play policy items that are not questionnaires

- **Account deletion (Play Policy — "Data deletion"):** apps that let users create an account must offer in-app deletion **and** a web-accessible deletion request URL. Both now exist — in-app at Settings → Delete my account ([F-014](../../05-planning/features/F-014-account-management.md)), and the URL is [site/delete-account.html](site/delete-account.html), **pending publication**. [F014-T4](../../05-planning/features/F-014-account-management.md) is still open: the flow has never run against a live account.
- **Target API level:** `targetSdk 36`, measured in the merged manifest of the 2026-08-01 release bundle — above Play's current floor. Re-check at submission; the requirement moves every August.
- **App signing:** upload key **regenerated 2026-08-01** after the original was lost with the Mac; see [release-signing.md](release-signing.md). Enrol in Play App Signing at first upload — and then register Play's app-signing SHA-1 with Firebase, or Google Sign-In fails for every tester ([runbook Phase 5.3](play-store-runbook.md#53--after-the-first-upload-add-plays-app-signing-sha-1-to-firebase)).
- **Ads:** declare **contains no ads**.
- **News / COVID / financial / health declarations:** all "no".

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
| **Location → Approximate location** | Yes | No | **Optional** | App functionality | Yes |
| **Location → Precise location** (a dog's map pin, ~38 × 19 m) | Yes | No | **Optional** | App functionality | Yes |
| **Photos and videos → Photos** | Yes | No | Required | App functionality | Yes |
| **Messages → Other in-app messages** | Yes | No | Optional | App functionality | Yes |
| **App activity → Other user-generated content** (dog profiles) | Yes | No | Required | App functionality | Yes |

> **Scan records were removed from that last row on 2026-08-01, because they do not exist.** Nothing writes the `scans` collection — the only reference in the app is the *deletion* path reading it (`account_deletion_repository.dart:100`), and F-011-T7 is open. Declaring data we do not collect is as much a mismatch as omitting data we do. **When F-011-T7 lands, this row, [privacy-policy.md](privacy-policy.md) and [site/privacy.html](site/privacy.html) all change in the same commit.**

**Explicitly NOT collected** — answer "No" to all of these: financial info, health/fitness, contacts, calendar, SMS/call logs, browsing history, search history, installed apps, device or advertising IDs, crash logs, diagnostics, product interaction analytics.

> The app integrates **no** analytics, crash-reporting, or advertising SDK. Do not tick "Crash logs" or "Diagnostics" out of caution — they would be untrue. If Crashlytics or Analytics is ever added, this table changes first.

**Location wording, if the reviewer asks:** a dog's area is a geohash-5 cell (≈5 km), saved with the dog and sent once with a scan (used for ranking, then discarded). A dog's map pin is a geohash-8 cell (≈38 × 19 m) at a spot the user picks, which Play counts as precise. The user's own position and any location history are never stored.

---

## Apple — Privacy Nutrition Labels (App Store Connect → App Privacy)

**Does this app collect data?** → **Yes**
**Do you or your third-party partners use data for tracking?** → **No** (so no App Tracking Transparency prompt is required)

For every type below: **Linked to the user = Yes**, **Used for tracking = No**, **Purpose = App Functionality** only.

| Apple category | Type | Notes |
|---|---|---|
| Contact Info | Email Address | Firebase Auth |
| Contact Info | Name | Chosen display name |
| Identifiers | User ID | Firebase UID |
| Location | Coarse Location | geohash-5 (~5 km): a dog's area; the scan-time cell is discarded after ranking |
| Location | Precise Location | a dog's map pin, geohash-8 (~38 × 19 m), at a spot the user picks (ADR-0033, policy § 6.2). Added 2026-11-27 |
| User Content | Photos or Videos | Dog photos; EXIF stripped client-side |
| User Content | Other User Content | Comments on dog pages, reports, dog pages, "Is this the dog?" scan confirmations |

Do **not** declare: Purchases, Financial Info, Health & Fitness, Contacts, Browsing/Search History, Usage Data, Diagnostics, Advertising Data, Sensitive Info.

This must match `app/ios/Runner/PrivacyInfo.xcprivacy`, which declares the same seven types plus one required-reason API (`NSPrivacyAccessedAPICategoryUserDefaults`, reason `CA92.1`, for `shared_preferences`).

---

## Permission justifications

| Permission | Platform | Why | If denied |
|---|---|---|---|
| Camera | both | Photographing a dog is the app's core input, for registration and scanning | Photo-library picker still works; a designed explainer is shown |
| Photo library | both | Choosing an existing dog photo instead of taking one | Camera still works |
| Approximate location | both | Distinguishing look-alike dogs across neighbourhoods | **Everything still works**; matching is slightly less precise |

iOS usage strings live in `app/ios/Runner/Info.plist` and are already written in plain language. Apple rejects vague ones ("this app needs location") — the current strings say what is stored and what is not, and should not be shortened.

**Android:** `ACCESS_COARSE_LOCATION` only. `ACCESS_FINE_LOCATION` must **not** be requested — it would contradict every declaration above. Verify with `aapt dump permissions` on the built AAB before uploading.

---

## Content rating questionnaire

Answer honestly; the answers below reflect the app as built.

| Question | Answer |
|---|---|
| Violence, sexual content, profanity, drugs, gambling | No to all |
| **Does the app allow users to interact or exchange content?** | **Yes** — comments on dog profiles |
| Can users share their location with other users? | **No** for the user's own location. A dog's map pin (≈40 m) is visible to signed-in users, and pets are off the map unless the owner turns the pin on |
| Does the app allow purchase of digital goods? | No |
| Is there user-generated content that is not moderated? | **Yes** — comments are checked against a blocklist before posting; beyond that, moderation is report + block + maintainer triage within 24 hours |

Expected outcomes: **Play — Teen/PEGI 12** (user interaction + UGC push it above Everyone); **Apple — 12+**.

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

- **Account deletion (Play Policy — "Data deletion"):** apps that let users create an account must offer in-app deletion **and** a web-accessible deletion request URL. Both now exist — in-app at Settings → Delete my account ([F-014](../../05-planning/features/F-014-account-management.md)), and the URL is [site/delete-account.html](site/delete-account.html), **pending publication**. [F014-T4](../../05-planning/features/F-014-account-management.md) is still open: the flow has never run against a live account.
- **Target API level:** `targetSdk 36`, measured in the merged manifest of the 2026-08-01 release bundle — above Play's current floor. Re-check at submission; the requirement moves every August.
- **App signing:** upload key **regenerated 2026-08-01** after the original was lost with the Mac; see [release-signing.md](release-signing.md). Enrol in Play App Signing at first upload — and then register Play's app-signing SHA-1 with Firebase, or Google Sign-In fails for every tester ([runbook Phase 5.3](play-store-runbook.md#53--after-the-first-upload-add-plays-app-signing-sha-1-to-firebase)).
- **Ads:** declare **contains no ads**.
- **News / COVID / financial / health declarations:** all "no".

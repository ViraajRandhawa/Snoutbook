# Supabase move: legal and store text drafts

> **Purpose:** Every public text that changes when the app moves from Firebase to Supabase ([ADR-0049](../../02-architecture/decisions/ADR-0049-supabase.md)), drafted ready to paste.
> **Class:** Living · **Status:** Draft. Nothing here is published. Vortex publishes it on cutover day, not before.
> **Up:** [Store submission](README.md) · **Related:** [Cutover runbook](../supabase-cutover.md) · [Privacy policy notes](privacy-policy.md) · [Data declarations](data-declarations.md) · [`site/`](../../../site/README.md)

**When.** The privacy policy changes in the same hour as cutover step 3 (the AI service switching to Supabase). It must not change earlier: until then the text describes Firebase, and that is still true.

**How.** Edit `site/privacy.html` on a branch, then merge it, and Vercel publishes it. Set the "Last updated" date to the cutover date. Clause 19.1 says material changes are announced in the App. The TestFlight note for the cutover build does that ("Snoutbook has moved to a new home; see the privacy policy").

## 1. `site/privacy.html`

### 1.1 Section 10: replace the Google Firebase entry

Now:

> **Google Firebase** — Authentication, the database (Dog Records, photographs, scan confirmations, Map Pins, comments and the Pack Board) and technical logs. The database is located in Mumbai, India. Authentication records are held on Google's global infrastructure. Photographs added before 16 November 2026 may also be held in Google Cloud Storage in the United States.

New (two entries):

```html
<div><dt>Supabase</dt><dd>Supabase, Inc. (United States): authentication, the database (Dog Records, scan confirmations, Map Pins, comments and the Pack Board), the storage of photographs, and technical logs. The database, the photographs and the authentication records are located in Mumbai, India.</dd></div>
<div><dt>Google Firebase</dt><dd>Until [cutover date + 30 days] only: a copy of the data held before [cutover date], which can no longer be changed, kept in case the move to Supabase has to be reversed and then deleted. Photographs added before 16 November 2026 may also be held in Google Cloud Storage in the United States until then.</dd></div>
```

After the 30 days (runbook "After 30 days"), delete the Google Firebase entry.

### 1.2 Section 10: the Modal entry

The Modal AI service reads Firestore and accepts only Firebase sign-ins, so the Supabase build does not use it. Its upkeep tasks move to pg_cron and berry (ADR-0049 § 5). Delete the Modal entry, and in 7.2 delete the sentence "If the server in India is unavailable or busy, the same request is sent to a server rented from Modal Labs, Inc. in the United States." Then change the last sentence to "The server does not keep the picture or the area cell after the scan has been answered."

If the fallback is ever brought back on Supabase, both sentences come back with it.

### 1.3 Section 10: the Resend entry

The berry upkeep sends two kinds of notice: reports, and new accounts (the signup notice the Modal upkeep already sends today, `SIGNUP_ALERTS_LIVE`). The second kind is not in the policy now, so add it:

```html
<div><dt>Resend</dt><dd>Resend, Inc. (United States): sends the account emails to the User's own address (confirmation, password reset and one welcome message; Resend receives that address), and report notices (clause 9.3) and notices of new accounts to Snoutbook's inbox. A notice of a new account says when it was made, how the User signs in and whether a dog has been added; it does not name the User.</dd></div>
```

That is what `compose_signups` in `ai-service/app/admin/supa/upkeep.py` writes; keep the two in step.

### 1.4 New clause 5.10: notifications

The policy does not mention push notifications yet, although round 7 sends them. The Supabase build keeps, for each device that turns notifications on, its push token and the area cells it asked to hear about (`push_devices`, `push_cells`). Add:

```html
<p>5.10 <strong>Notifications.</strong> If a User turns on notifications, the device sends Snoutbook its notification token and the cells (approximately 5 km across) of the areas the User chose to hear about. They are stored with the token until the User turns notifications off or deletes the account, and are used only to send the notifications the User chose. On iPhone, notifications are delivered by the Apple Push Notification service.</p>
```

Then extend the Apple entry in section 10:

```html
<div><dt>Apple</dt><dd>The Apple Push Notification service, which delivers notifications to iPhones (clause 5.10); the device's map look-up, only when a User types an area (clause 5.5); and Apple Maps, only when a User opens a dog walk there.</dd></div>
```

### 1.5 No change

- 7.3 ("stored in Snoutbook's database"), 11 (transfers), 16.1 ("server-side rules"; now row-level security) and the deletion clauses all stay true as written.
- Sign-in: Google Sign-In stays only if Q2 of the plan keeps Google. If it does not, the Sign-in entry becomes "Sign in with Apple, only where the User chooses it", and the email row in section 3 loses "Google Sign-In".

## 2. `site/terms.html`

No mention of Firebase or Google, so there is no change.

## 3. App Store: App Privacy answers

The data types do not change: email address, user ID, name, photos, coarse and precise location, and other user content. None is used for tracking.

- **Push token:** under Apple's definitions a notification token is not a "Device ID" (that means an advertising or other device-level identifier), and the current answers do not list one. Leave it as it is.
- **Data linked to the user:** unchanged.
- The provider changes, but the label has no field for providers.

## 4. `app/ios/Runner/PrivacyInfo.xcprivacy`

- No Firebase entries to remove: the file declares only what Snoutbook collects, and each SDK ships its own manifest. The cutover build still includes `firebase_auth`, for the claim. The build after it drops `firebase_auth` and with it that manifest.
- Only one comment changes, `<!-- Firebase Auth account identity. -->`, which becomes `<!-- Account identity (Supabase Auth). -->` in the commit that drops Firebase.
- `UserDefaults` (CA92.1) stays: `shared_preferences` also holds the claim's done flag.

## 5. Google Play Data safety

Android is not part of the cutover build. When it is, the answers are the same as the App Store's, with Supabase as the processor.

## 6. APNs setup (replaces `review/apns-setup.md` steps 1 and 3 for the Supabase build)

The Supabase build sends pushes from berry straight to Apple, so the Google Cloud step and the Firebase step go away. What is left for Vortex:

1. **Make the APNs key** (Apple Developer, about 3 minutes). This is step 2 of the old note, unchanged: Keys → + → "Snoutbook push" → tick APNs (Sandbox & Production) → Register → Download the `.p8` (it downloads only once). Note the Key ID and Team ID.
2. **Put it on berry.** Copy the `.p8` to `/srv/appdata/snoutbook-ai/supabase/apns.p8` (owner vortex, mode 600; General can do this from a file you hand over). Add `SNOUTBOOK_APNS_KEY_ID=<Key ID>` and `SNOUTBOOK_APNS_TEAM_ID=<Team ID>` to `/srv/docker/.env`. Never paste the key into a chat or a commit.
3. **Push for the app ID** (`com.snoutbook.app`) and a fresh provisioning profile. This is step 4 of the old note, unchanged.
4. **How to tell it works:** the same test as before. On berry, a failure is logged as `push: … not sent`, with Apple's reason (`BadDeviceToken`, `InvalidProviderToken` = wrong key or Key ID, `DeviceTokenNotForTopic` = wrong bundle id).

The topic the AI service sends with is the bundle id `com.snoutbook.app` (`APNS_TOPIC`, `deploy/berry/compose.supabase.yaml`).

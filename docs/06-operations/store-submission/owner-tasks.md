# Owner Tasks — the things a session cannot do for you

> **Purpose:** Every remaining step that needs a human: a browser session, a payment, a legal decision, or a credential no automation can hold. Each one says *why* it cannot be automated, so nobody re-tries it from a session and wastes the turn.
> **Class:** Living (items are checked off and dated, never deleted) · **Status:** Active
> **Up:** [Store Submission Pack](README.md) · **Related:** [App Store Runbook](app-store-runbook.md) — the full sequence, of which this is the human subset

> **For the App Store 1.0 submission, the current list is [app-store-1.0.md § Owner steps](app-store-1.0.md#owner-steps-in-order) (2026-11-27).** The items below are older and mostly done.

Written 2026-08-01, when the production backend was built out as far as credentials allowed. Everything **not** on this list is either already done ([prod-setup.md](prod-setup.md)) or something a session can do on request.

Ordered by lead time, not by effort. Item 1 has a queue measured in days; the rest are minutes-to-hours once you sit down.

**Cleared since this was written (all on 2026-08-01):** item 2 (Admin-SDK credentials — never actually a blocker, and now granted anyway), item 3 (Google Sign-In on prod), and item 8 (Play feature graphic — drawn).

> **⚠️ Re-scoped 2026-08-01 (session 004): the Mac is gone, and the project pivoted to Android.** Two consequences you need to know about:
>
> - **Item 6 changed meaning.** The keystore it told you to back up was lost with the Mac. A new one was generated on Windows — safe *only* because nothing had ever been uploaded to Play. Backing it up is now the most urgent item on this page, not a housekeeping note.
> - **Item 1 (Apple) is no longer the critical path.** It still blocks iOS entirely, but nothing on the Android route waits for it. The lead-time item for Android is **item 7**, below.

---

## 1. 🔴 Apple Developer Program — US$99/year

**Why not automatable:** payment, legal identity verification, and Apple's enrolment flow is browser-only with 2FA.

<https://developer.apple.com/programs/enroll>

- Enrol with **`viraajrandhawa27@gmail.com`** — that Apple ID already holds the Development certificate and team `CHU4DVSB5W`, so nothing downstream needs migrating.
- Choose **Individual** unless Snoutbook is a registered company. Individual is usually approved in 24–48 hours; **Organization needs a D-U-N-S number and takes one to three weeks.**
- ⚠️ Individual enrolment publishes the app under your **legal personal name** on the store listing. If Snoutbook must appear under a brand, that is Organization enrolment — decide before you pay, because switching later means a new account.

**How you'll know it worked:** `security find-identity -v -p codesigning` starts listing an **`Apple Distribution:`** identity alongside the existing `Apple Development:` one. Until then, no App Store build can be signed, and runbook Phases 2–6 cannot start.

**Blocks:** everything iOS. This is the critical path.

---

## 2. 🟢 *(Cleared 2026-08-01 — no longer needed for chat rooms)* Admin-SDK credentials

**Originally filed as a blocker, and it was wrong.** Seeding `chatRooms` was assumed to require application-default credentials, whose login is an interactive browser flow. It does not: the Firestore **REST API** accepts a plain `gcloud auth print-access-token`, which this machine already has, and writes with the same merge semantics as the Admin SDK. `tools/seed_chat_rooms.js --rest` uses that path, and both projects are now seeded with 13 rooms.

Still worth running at some point, because it is one command and it makes the Admin-SDK path work directly:

```
! gcloud auth application-default login
! gcloud auth application-default set-quota-project pawid-app-prod2
```

`ai-service/scripts/backfill_embeddings.py` still wants ADC. That only matters on a model swap, not before launch.

---

## 3. ✅ Enable Google Sign-In on the prod Firebase project — **DONE 2026-08-01**

**Why not automatable:** turning on the Google provider creates an OAuth 2.0 client and, first time, an OAuth consent screen. That requires accepting Google's OAuth branding terms — a click-through legal acceptance, not an API call. The Identity Toolkit admin API will accept a provider config but cannot mint the client or accept the terms.

**Done by the owner on 2026-08-01** and verified independently: `defaultSupportedIdpConfigs` reports `google.com | enabled: True` on `pawid-app-prod2`. All three providers the app uses — Anonymous, Email/Password, Google — are live on prod.

*(For reference, the route was: Firebase console → **pawid-app-prod2** → Build → Authentication → Sign-in method → **Google** → Enable → public-facing name + support email → Save.)*

Already done for you on prod, so don't redo these: **Anonymous** and **Email/Password** are enabled, and the Android upload key's SHA-1 *and* SHA-256 are registered on the prod Android app.

**Done by the owner on 2026-08-01, and Google sign-in was then confirmed working on prod on the iPhone 12.** Enabling it minted the prod OAuth clients; the console offers `GoogleService-Info.plist` / `google-services.json` downloads at that point, which **this project does not use and must not install** — Firebase is configured from `firebase_options_prod.dart`, selected at runtime by `--dart-define=ENV`, and a static config file in the bundle would hardcode one project and undo that switch. Their values were checked against the Dart config and matched (`GOOGLE_APP_ID`, `PROJECT_ID`, `BUNDLE_ID`).

> **Correction — the follow-up this section used to demand does not exist.** It previously said "iOS needs the prod reversed-client-ID URL scheme in `Info.plist`". It does not: prod sign-in was verified working on device with **no** prod reversed-client-ID registered, which proves `signInWithProvider` calls back on the Firebase-app-ID scheme (`app-1-91690328901-ios-56d2a5301cd17aa1c4d42c`, already present) and nothing else. The dev reversed-client-ID still sitting at `Info.plist:46` is therefore **vestigial**, left from the pre-[BUG-003](../../07-tracking/bugs.md) GIDSignIn-era setup — harmless, but it is not load-bearing and should not be mirrored for prod. **No rebuild was needed** to pick up the change; enabling the provider was sufficient.

---

## 4. 🟡 Decide and publish the privacy policy

**Why not automatable:** it names a legal entity, makes commitments on your behalf, and must live at a URL you control. A session can write every word — it has — but it cannot decide who "we" is or accept liability for the claims.

The text is written and accurate to what the code does: [privacy-policy.md](privacy-policy.md). Three placeholders need your decisions.

### 4a. Fill the placeholders

| Placeholder | The decision behind it |
|---|---|
| `[CONTACT EMAIL]` | The address that will receive data-subject requests and must be answered within 30 days. `viraajrandhawa27@gmail.com` works, but it is then **public on the App Store listing forever**. A forwarding alias is worth the ten minutes. |
| `[ENTITY]` | Who the data controller is. **If you enrol as an Individual, this is you personally, by legal name** — the same name that will appear on the listing. If a company is formed later this needs reissuing, so it is worth settling with item 1 rather than after. |
| Deletion route | Already true in the app (Settings → Delete my account) — it just needs naming in the policy text alongside the email fallback. |

### 4b. Publish it at a public URL

Both stores require a URL that resolves for an anonymous visitor. **A 404 here is a rejection**, and it is checked on every submission.

Cheapest route that works: a small **public** GitHub repo with GitHub Pages on. Not this repo — it is private, and making it public would publish the whole Dev OS including the bug registry.

```
new public repo "pawid-site" → add privacy.md (and a contact page for the
Support URL, which App Store Connect also requires) → Settings → Pages →
Deploy from branch → main /root
```

Gives you `https://<user>.github.io/pawid-site/privacy` in about two minutes.

### 4c. Play needs the deletion URL specifically

Google Play's Data deletion policy wants a **publicly reachable URL** describing how to delete an account and what is retained — *in addition to* the in-app route. A named section of the published policy satisfies it; absence does not.

**Blocks:** App Store Connect submission (Privacy Policy URL is a required field) and Play's Data safety form.

---

## 5. 🟡 Answer Q-002 — is "Snoutbook" the name you're shipping?

**Why not automatable:** a trademark judgement and a branding decision.

- Search the [Indian trademark registry](https://tmrsearch.ipindia.gov.in/tmrpublicsearch/) and the App Store / Play for "Snoutbook".
- **This stopped being a "should decide" on 2026-08-01.** A package name is permanent from the first upload: Android moved from `com.pawid.pawid` to `com.snoutbook.app` on 2026-12-18, before any upload, to match iOS (2026-11-13). The upload key is `CN=Snoutbook upload key`.

Record the answer in [open-questions.md](../../07-tracking/open-questions.md) either way. "We checked and it's fine" is a result worth writing down.

**Blocks:** runbook Phase 2 (registering the App ID). Cheap to change now; impossible after the first upload.

---

## 6. 🔴 Back up the Android upload keystore — **the most urgent item on this page**

**Why not automatable:** a session must not copy signing material to any location it chose, and cannot reach your password manager or external drive.

**This already went wrong once.** The keystore this section used to describe lived only on the Mac, was never backed up, and is gone. It cost nothing because nothing had been uploaded to Play yet — a replacement was generated on Windows on 2026-08-01. **That grace period ends at the first upload.**

Two files, both on the Windows box only:

- `C:\Users\Viraaj\.pawid-keys\pawid-upload.jks`
- `C:\Users\Viraaj\Downloads\DogScanning\app\android\key.properties` (holds the passwords; gitignored, verified)

**After the first upload, losing these without Play App Signing means Snoutbook can never be updated under `com.snoutbook.app`.** Copy both into a password manager — attach the `.jks` to the entry so the passwords travel with it.

Current fingerprints, already registered on prod Firebase:

```
SHA-1   33:2A:05:64:D5:D2:CF:14:AD:18:03:EB:96:8B:6F:A2:46:C4:0E:F6
SHA-256 5C:33:9E:3E:68:6D:39:CA:F8:67:04:98:72:8A:B5:57:FF:E4:73:3B:FE:0F:46:84:25:D2:43:BC:3F:2C:A2:A2
```

*(The old `FA:C7:39:7B…` pair is still registered and is inert — see [release-signing.md](release-signing.md).)*

**Tick "Use Play App Signing" at the first upload.** It converts an unrecoverable key loss into a support ticket — and it has one consequence that will otherwise look like a bug in the app: see item 7a.

---

## 7. 🔴 Google Play Developer account — is the 12-tester clock running?

**Why not automatable:** the account state is behind your login, and only you can see the dashboard.

You have paid the US$25. What a session cannot determine is whether Google is requiring the **closed-testing gate**: personal (individual) developer accounts created after November 2023 must run a closed test with **at least 12 testers opted in for 14 continuous days** before they may apply for production access. Organisation accounts are exempt.

<https://play.google.com/console> → the dashboard says so plainly.

**If it applies, this is the Android critical path** — fourteen days is a floor, the clock only runs while twelve testers are simultaneously opted in, and it restarts if you drop below twelve. Recruit fifteen. Everything else on the Android route can be finished during that fortnight.

Sequence: [play-store-runbook.md](play-store-runbook.md).

### 7a. After the first upload — one console copy-paste that prevents a fake bug

Play App Signing re-signs your bundle with **Google's** key, so what testers install carries a fingerprint Google sign-in has never been told about. **Google sign-in will work on a sideloaded build and fail for every Play tester.**

After the first upload, copy the **app signing key**'s SHA-1 from Play Console and create an Android OAuth client for `com.snoutbook.app` with it in Google Cloud project `pawid-app-dev2`: click by click in [runbook Phase 5.3](play-store-runbook.md#53--after-the-first-upload-give-google-sign-in-plays-app-signing-sha-1). It takes two minutes and it is not optional.

---

## 8. ✅ Play feature graphic — **DONE 2026-08-01**

> Out of date since 2026-12-26: these files and their script showed PawID and the old paw icon, and are removed. Today's: [listing-copy.md § Google Play graphics](listing-copy.md#google-play-graphics).

Drawn from the app's own paw mark and palette by `tools/make_play_assets.py`, so the listing and the launcher icon cannot drift apart: `assets/play/feature-graphic-1024x500.png`.

The same script produced the 512 × 512 Play icon and re-canvassed the eight screenshots to **1434 × 2868**. That last one was not cosmetic — the 6.9" iPhone captures are 1:2.173, and **Play rejects any phone screenshot taller than 2:1**. They are padded, not cropped, so no pixel of the app was lost.

Still missing, deliberately: **a scan-result screenshot.** It needs a genuine scan, and staging one with an invented confidence is the over-claiming [Principle 5](../../01-product/product-principles.md) forbids. Capture it on a real field test.

---

## 9. ✅ Publish the public site — **DONE 2026-08-07**

Published on the owner's instruction to <https://github.com/ViraajRandhawa/pawid-site> (public), GitHub Pages serving from `main` at `/`. All four paths verified **200 to an unauthenticated client**, with a `404` control confirming the check was real:

| URL | Console field it satisfies |
|---|---|
| <https://viraajrandhawa.github.io/pawid-site/> | App Store Connect **Support URL** |
| <https://viraajrandhawa.github.io/pawid-site/privacy.html> | **Privacy Policy URL** — both stores |
| <https://viraajrandhawa.github.io/pawid-site/delete-account.html> | Play **Data deletion URL** |

> 🔴 **The operator name in the policy was wrong, and it was caught by asking rather than by reading.** Every page said **Navneet Randhawa**, inherited from the repo's git author when the placeholders were filled on 2026-08-01. The legal name on the Google Play Developer account is **Viraaj Randhawa** — Play publishes that name on the listing, so shipping it as written would have put a *different controller* in the privacy policy than on the store record. That is a compliance mismatch, not a typo, and both consoles compare the two. Corrected in `site/privacy.html` (the only page that names an operator) and in the canonical [privacy-policy.md](privacy-policy.md) before the first push, so the wrong name was never public.
>
> The effective date was also bumped 1 → **7 August 2026**, publication having slipped six days.
>
> **Since 2026-12-01** the privacy page at this address is only a link to <https://www.snoutbook.in/privacy>, the policy of 25 November 2026. The URLs to give the stores are in [listing-copy.md](listing-copy.md).

**Still yours to do:** open all three on a **phone, in a private window**. `curl` proves they resolve anonymously; it does not prove they *read* well on the device a reviewer will use.

---

## Not on this list, and deliberately so

**BUG-032** (a scan card once named a dog the service never ranked) is staying open by your decision on 2026-08-01, to be patched after release. It is recorded in [bugs.md](../../07-tracking/bugs.md) as an accepted-at-launch risk rather than as an oversight — the distinction matters if it ever recurs in front of a user.

**`field-v1`** — measuring the recognition core on real Indian street dogs rather than web photos of Western pedigree dogs — is not a store requirement and does not block submission. It is the honest answer to [R-004](../../07-tracking/risks.md), and TestFlight with real users is the fastest way to get it.

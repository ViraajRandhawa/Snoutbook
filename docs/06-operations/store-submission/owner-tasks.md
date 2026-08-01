# Owner Tasks — the things a session cannot do for you

> **Purpose:** Every remaining step that needs a human: a browser session, a payment, a legal decision, or a credential no automation can hold. Each one says *why* it cannot be automated, so nobody re-tries it from a session and wastes the turn.
> **Class:** Living (items are checked off and dated, never deleted) · **Status:** Active
> **Up:** [Store Submission Pack](README.md) · **Related:** [App Store Runbook](app-store-runbook.md) — the full sequence, of which this is the human subset

Written 2026-08-01, when the production backend was built out as far as credentials allowed. Everything **not** on this list is either already done ([prod-setup.md](prod-setup.md)) or something a session can do on request.

Ordered by lead time, not by effort. Item 1 has a queue measured in days; the rest are minutes-to-hours once you sit down.

**Cleared since this was written (all on 2026-08-01):** item 2 (Admin-SDK credentials — never actually a blocker, and now granted anyway) and item 3 (Google Sign-In on prod). **Item 1 is the only red left.**

---

## 1. 🔴 Apple Developer Program — US$99/year

**Why not automatable:** payment, legal identity verification, and Apple's enrolment flow is browser-only with 2FA.

<https://developer.apple.com/programs/enroll>

- Enrol with **`viraajrandhawa27@gmail.com`** — that Apple ID already holds the Development certificate and team `CHU4DVSB5W`, so nothing downstream needs migrating.
- Choose **Individual** unless PawID is a registered company. Individual is usually approved in 24–48 hours; **Organization needs a D-U-N-S number and takes one to three weeks.**
- ⚠️ Individual enrolment publishes the app under your **legal personal name** on the store listing. If PawID must appear under a brand, that is Organization enrolment — decide before you pay, because switching later means a new account.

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

## 5. 🟡 Answer Q-002 — is "PawID" the name you're shipping?

**Why not automatable:** a trademark judgement and a branding decision.

- Search the [Indian trademark registry](https://tmrsearch.ipindia.gov.in/tmrpublicsearch/) and the App Store / Play for "PawID".
- **This stopped being a "should decide" on 2026-08-01.** A bundle ID is permanent from the first upload: `com.pawid.pawid` can never be changed or reused, on either store. The keystore also carries `CN=PawID`.

Record the answer in [open-questions.md](../../07-tracking/open-questions.md) either way. "We checked and it's fine" is a result worth writing down.

**Blocks:** runbook Phase 2 (registering the App ID). Cheap to change now; impossible after the first upload.

---

## 6. 🟡 Back up the Android upload keystore — *do this before the first upload, not after*

**Why not automatable:** a session must not copy signing material to any location it chose, and cannot reach your password manager or external drive.

Two files, both currently on this Mac only:

- `~/.pawid-keys/pawid-upload.jks`
- `/Users/navneetrandhawa/PawID/app/android/key.properties` (holds the passwords; gitignored, correctly)

**Losing the keystore means PawID can never be updated under `com.pawid.pawid` on Play.** No support ticket recovers it. Copy both to encrypted storage — a password manager's file attachment is ideal because the passwords travel with the keystore.

For reference, the fingerprints already registered on prod Firebase:

```
SHA-1   FA:C7:39:7B:96:62:7F:F8:8D:FF:8F:6F:9E:EE:8D:F3:93:8C:B6:84
SHA-256 10:53:6A:CC:2F:0E:23:0F:D1:CD:0C:EF:52:AD:FF:52:C5:C0:36:FD:6C:C5:EF:E5:6D:EA:B8:BB:8B:52:39:D6
```

---

## 7. 🟢 Google Play Developer account — US$25 one-off

**Why not automatable:** payment and identity verification.

<https://play.google.com/console/signup>. Only needed when you want Android on the store; iOS does not wait for it. Google now also requires identity verification and, for personal accounts created recently, a **12-tester / 14-day closed test** before production access — worth starting early precisely because of that delay.

---

## 8. 🟢 Play feature graphic — 1024 × 500

**Why not automatable:** it is a design artefact, and a generated one will look generated. Play makes it mandatory; the App Store does not ask for it.

The 1024 icon (`assets/app-icon-1024.png`) and the eight screenshots are done. If you want, a session can draft a feature graphic from the existing paw mark and palette — say so and it will.

---

## Not on this list, and deliberately so

**BUG-032** (a scan card once named a dog the service never ranked) is staying open by your decision on 2026-08-01, to be patched after release. It is recorded in [bugs.md](../../07-tracking/bugs.md) as an accepted-at-launch risk rather than as an oversight — the distinction matters if it ever recurs in front of a user.

**`field-v1`** — measuring the recognition core on real Indian street dogs rather than web photos of Western pedigree dogs — is not a store requirement and does not block submission. It is the honest answer to [R-004](../../07-tracking/risks.md), and TestFlight with real users is the fastest way to get it.

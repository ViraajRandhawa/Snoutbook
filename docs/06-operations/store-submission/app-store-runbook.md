# App Store Runbook — iOS, first submission

> **Purpose:** The ordered sequence that takes Snoutbook from this repo to a live App Store listing — every console click, every command, and the specific rejections this app is exposed to.
> **Class:** Stable (procedure) · **Status:** Active
> **Up:** [Store Submission Pack](README.md) · **Related:** [Owner Tasks](owner-tasks.md) (the *human* steps) · [Prod Setup](prod-setup.md) (the *environment*) · [Release Checklist](../release-checklist.md) (the *gate*) · [Listing Copy](listing-copy.md) (the *words*) · [Data Declarations](data-declarations.md) (the *forms*) · [Release Signing](release-signing.md) (the *keys*)

This is the **how**. What to paste into each field lives in [listing-copy.md](listing-copy.md) and [data-declarations.md](data-declarations.md); this document never repeats them, it says *when* to open them. The steps that need *you* rather than a session are collected in [owner-tasks.md](owner-tasks.md), with the reason each one can't be automated.

Verified against the repo on **2026-08-01**. Phase numbers are dependency order, not preference — Phase 3 cannot start before Phase 0 has cleared Apple's queue.

## Next time you say "let's publish now"

> **2026-11-13: there is no Mac any more.** Phases 2.2 (certificate) and 3 (build + upload) below assume Xcode on a Mac. They are replaced by **[testflight-ci.md](testflight-ci.md)**: signing through the App Store Connect API and builds on a GitHub macOS runner. The `security find-identity` row of the table below no longer applies. The Developer Program membership (owner task 1) is approved.

A session picks up here. In order: read [owner-tasks.md](owner-tasks.md) and check which items are still open, then

| If this is true | Do |
|---|---|
| `security find-identity -v -p codesigning` lists an **Apple Distribution** identity | Phase 2.3 → 3 → 4. You are actually shipping |
| It lists only **Apple Development** | Stop. [Owner task 1](owner-tasks.md#1--apple-developer-program--us99year) has not cleared; nothing else unblocks it |
| Google Sign-In now shows enabled on prod | Add the prod reversed-client-ID URL scheme to `ios/Runner/Info.plist` ([owner task 3](owner-tasks.md#3--enable-google-sign-in-on-the-prod-firebase-project)) |
| The privacy policy resolves at a public URL | Fill it into App Store Connect, Phase 5 |

Everything a session *could* do without you is already done. [prod-setup.md](prod-setup.md) is the record of what exists.

---

## Where the project actually stands

Green, measured today, not remembered:

| | |
|---|---|
| Flutter tests | 120/120 pass |
| `flutter analyze lib test integration_test test_driver` | no issues |
| AI service | 108 pytest pass · `ruff` clean · `mypy` clean on 30 files |
| Deployed pipeline | dev and prod both `/v1/healthz` ok → `cascade-ssdlite-frcnn-v1` + `dinov2-s-v2`, `2026-07-e` |
| iOS bundle | `com.snoutbook.app`, display name `Snoutbook`, deployment target 13.0, iPhone-only |
| Prod backend | **Live** — `pawid-app-prod2` fully provisioned, AI service at `https://pawid-ai-91690328901.asia-south1.run.app` ([prod-setup.md](prod-setup.md)) |
| Privacy manifest | `PrivacyInfo.xcprivacy` present in the built bundle |
| Export compliance | `ITSAppUsesNonExemptEncryption=false` — no per-upload question |
| Permission strings | camera / photos / when-in-use location, all written in plain words |
| Account deletion | built and reachable at Settings → Delete my account |
| Screenshots | 8 real ones at 1320 × 2868 (6.9") in `assets/screenshots/` |

**Neither the build nor the backend is blocking you any more.** Four things are, all in Phase 0, and [owner-tasks.md](owner-tasks.md) says why each needs a human.

---

## Phase 0 — the long-lead item, today

### 0.1 Buy the Apple Developer Program membership · **only you can do this**

<https://developer.apple.com/programs/enroll> — US$99/year.

Choose **Individual**, not Organization, unless Snoutbook is already a registered company. Organization enrolment requires a D-U-N-S number and takes one to three *weeks*; Individual is usually approved in 24–48 hours, sometimes same-day. Enrol with the Apple ID `viraajrandhawa27@gmail.com` — that account already holds the Development certificate and team `CHU4DVSB5W`, so everything downstream lines up without a migration.

Nothing else in this runbook can complete until this clears. Start it before reading further.

> Individual enrolment publishes under your **legal personal name** on the store listing. If Snoutbook should appear under a brand, that is an Organization enrolment and a different (longer) timeline — decide now, because changing it later means a new account.

### 0.2 Answer Q-002 — is "Snoutbook" the name you are shipping?

[Q-002](../../07-tracking/open-questions.md) was answered on 2026-11-13: "PawID" was already taken on the App Store, so the app is **Snoutbook**, with the iOS bundle ID `com.snoutbook.app`. A bundle ID **can never be changed or reused** after the first upload. The trademark is still unchecked: search the [Indian trademark registry](https://tmrsearch.ipindia.gov.in/tmrpublicsearch/) for "Snoutbook" before the store listing goes public.

### 0.3 Publish the privacy policy at a public URL

[privacy-policy.md](privacy-policy.md) is written but carries three placeholders: `[CONTACT EMAIL]`, `[ENTITY]`, and the deletion route. The decision behind each, and the cheapest way to host it, are in [owner task 4](owner-tasks.md#4--decide-and-publish-the-privacy-policy). The URL must resolve for an anonymous visitor — App Review checks it, and a 404 is a rejection.

### 0.4 Verify account deletion on a real throwaway account

[F014-T4](../../05-planning/features/F-014-account-management.md). The flow has passed against fakes and the emulator and has **never been run against a live account**. App Review tests this specifically under Guideline 5.1.1(v), and this project has twice declared something done from code review and been wrong. See Phase 1.2 — it can now run against real prod.

---

## Phase 1 — production infrastructure ✅ *done 2026-08-01*

`pawid-app-prod2` is fully provisioned and the prod AI service is live at
**`https://pawid-ai-91690328901.asia-south1.run.app`** (`/v1/healthz` → cascade detector, `dinov2-s-v2`, `2026-07-e`, `indexSize: 0`, auth enforced).

Full inventory, the exact commands, and how to re-verify: **[prod-setup.md](prod-setup.md)**.

Nothing needs seeding for comments; the old `chatRooms` data is cleared at deploy time ([ADR-0021](../../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md)). `breeds` needs no seeding — [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) ships breed knowledge as a bundled asset, and the release checklist's "`breeds` seeded" line predates that ADR.

One verification remains:

### 1.1 Run the deletion verification against prod

On a real device, against the prod project, with a throwaway account: register a dog, post a message, delete the account, then confirm **all five**:

1. Sign-in with those credentials is impossible
2. No `users/{uid}` document survives
3. The dog's profile reads "Registered by a neighbor"
4. The message body survives, unattributed
5. The dog's photos are gone from Storage

Log the outcome in the devlog. Anything less and the F014-T4 checkbox stays open.

Build the test app against prod:

```bash
cd app && flutter run --release \
  --dart-define=ENV=prod \
  --dart-define=AI_BASE_URL=https://pawid-ai-91690328901.asia-south1.run.app
```

### 1.2 BUG-032 — shipping with it open, on the record

[BUG-032](../../07-tracking/bugs.md): a scan card named a dog the service never ranked. Observed once in sixteen, never reproduced, mechanism unestablished. A *confident wrong identification* is [R-001](../../07-tracking/risks.md) — the outcome this product least wants.

**Decided 2026-08-01: it ships open and gets patched after release.** Recorded here rather than left implicit, because the difference between an accepted risk and an overlooked one only becomes visible when it recurs in front of a user.

If it does recur, the next step is instrumentation rather than more scanning: log the resolved `dogId` alongside the rendered name and re-run `live_register_scan_loop_test.dart` until it reproduces. Leading hypothesis is the scan screen retaining the previous result while a new request is in flight.

---

## Phase 2 — identifiers and signing (needs Phase 0.1 approved)

### 2.1 Register the App ID

<https://developer.apple.com/account/resources/identifiers> → **+** → App IDs → App.

- Description: `Snoutbook`
- Bundle ID: **Explicit** → `com.snoutbook.app`
- Capabilities: leave everything off. Snoutbook uses no push, no HealthKit, no App Groups. Google Sign-In needs no entitlement — only the URL scheme already in `Info.plist`.

### 2.2 Let Xcode create the distribution certificate

```bash
open app/ios/Runner.xcworkspace
```

Runner → Signing & Capabilities → Team `CHU4DVSB5W`. `CODE_SIGN_STYLE` is already `Automatic`, so once the paid membership is live Xcode creates the Apple Distribution certificate and the App Store provisioning profile itself. Verify:

```bash
security find-identity -v -p codesigning
# Must now list "Apple Distribution: ..." — not only "Apple Development: ..."
```

If only the Development identity appears, the membership has not finished activating. Wait; do not hand-craft certificates.

### 2.3 Back up what you cannot regenerate

The Android upload keystore at `~/.pawid-keys/pawid-upload.jks` is outside the repo and **losing it means Snoutbook can never be updated under `com.pawid.pawid` on Play** — no support ticket recovers it. Copy it and `app/android/key.properties` to encrypted offline storage before the first upload, not after.

The iOS distribution certificate is regenerable from the Apple account, so it is a lesser worry — but export the `.p12` while you are there.

---

## Phase 3 — build and upload

### 3.1 Bump the build number

`pubspec.yaml` is at `1.0.0+1`. Every upload needs a build number App Store Connect has never seen; a rejected build burns its number permanently. Bump the `+N` on every single upload attempt.

### 3.2 Build the IPA against prod

```bash
cd app
flutter build ipa --release \
  --dart-define=ENV=prod \
  --dart-define=AI_BASE_URL=https://pawid-ai-91690328901.asia-south1.run.app
```

`ENV=prod` now selects the Firebase project **and** the AI service from one define (wired 2026-08-01). Anything unrecognised — `production`, `PROD`, a missing define — resolves to **dev**, so a typo lands on the disposable project rather than on prod.

Output: `build/ios/ipa/pawid.ipa`.

### 3.3 Verify before uploading, not after

```bash
unzip -l build/ios/ipa/pawid.ipa | grep -i "PrivacyInfo\|GoogleService"
codesign -dv --verbose=4 build/ios/Runner.app 2>&1 | grep -i "Authority\|Identifier"
```

`Authority` must read **Apple Distribution**. Also confirm the binary carries the prod URL and not the dev one — the most expensive mistake available here is a store build silently pointed at `pawid-ai-dev`.

### 3.4 Upload

Easiest path: **Xcode → Window → Organizer → Distribute App → App Store Connect**.

Scriptable alternative, using an App Store Connect API key from <https://appstoreconnect.apple.com/access/integrations/api>:

```bash
xcrun altool --upload-app -f build/ios/ipa/pawid.ipa -t ios \
  --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>
```

`altool` is on Apple's deprecation path; **Transporter.app** from the Mac App Store is the supported GUI equivalent if it stops working.

Processing takes 10–60 minutes. You get an email if the build is rejected at processing time — usually a missing icon size or an invalid entitlement, both of which the checks in 3.3 would have caught.

---

## Phase 4 — TestFlight before the store

Never submit a first build straight to review.

1. App Store Connect → your app → **TestFlight**
2. Add yourself as an **Internal Tester** (up to 100, no Beta App Review, available minutes after processing)
3. Install through the TestFlight app on a real iPhone and run the whole loop: create account → register a dog → scan → match → delete account
4. Only then add External Testers, which requires a Beta App Review (~24h) and a filled-in "What to Test"

This is also where the [Release Checklist](../release-checklist.md) § 4 device sweep happens — fresh install, permission denial, airplane mode, cold start.

---

## Phase 5 — the App Store Connect record

<https://appstoreconnect.apple.com> → Apps → **+** → New App. Platform iOS, bundle ID `com.snoutbook.app`, SKU `pawid-ios-001`.

Fill in this order — the questionnaires gate the submit button:

| Section | Source |
|---|---|
| Name, subtitle, promotional text, description, keywords | [listing-copy.md § Apple App Store](listing-copy.md#apple-app-store) |
| Privacy Policy URL | Phase 0.3 |
| Support URL | required; a GitHub Pages contact page is acceptable |
| App Privacy (nutrition labels) | [data-declarations.md § Apple](data-declarations.md#apple--privacy-nutrition-labels-app-store-connect--app-privacy) |
| Age Rating questionnaire | [data-declarations.md § Content rating](data-declarations.md#content-rating-questionnaire) |
| Screenshots — 6.9" required | `assets/screenshots/` (8 shots, already the right size) |
| App Review notes + demo account | [listing-copy.md § App Review notes](listing-copy.md#app-review-notes-paste-into-notes-in-app-store-connect) |
| Category | Primary: Lifestyle. Secondary: Utilities |
| Pricing | Free |

Because the target is now **iPhone-only**, App Store Connect will not demand iPad screenshots. If iPad support is ever wanted, `TARGETED_DEVICE_FAMILY` goes back to `"1,2"` and a 13" iPad screenshot set becomes mandatory.

**The review notes matter more than usual for this app.** A reviewer sitting in Cupertino has no street dog to photograph. Tell them explicitly that "Choose a photo" accepts a library image, and give them a demo account with a dog already registered so a scan can return a real match. A reviewer who cannot make the core feature do anything rejects under Guideline 2.1.

---

## Phase 6 — submit

Select the processed build, answer the export-compliance prompt (`ITSAppUsesNonExemptEncryption=false` should suppress it entirely), and **Add for Review**.

Choose **manual release** rather than automatic. Approval at 3am with nobody watching the first ten real scans is not what you want after [BUG-032](../../07-tracking/bugs.md).

Typical review: 24–48 hours.

---

## Compliance checklist (audited 2026-11-13)

Where the app stands against each App Review requirement it touches. The sections below explain the main risks in more detail. **The full legal list, Indian law included, is [launch-compliance.md](launch-compliance.md) (2026-11-16)**; it adds a 🔴 this table lacked: guideline 5.1.1(i) needs a privacy-policy link *inside* the app, and there is none yet.

| # | Requirement | State | What is left |
|---|---|---|---|
| 1 | **4.8 Login services.** Google sign-in needs Sign in with Apple beside it | ✅ Built (PR #7): button, provider-aware re-auth, entitlement, Firebase provider on prod + dev | Test on a device from TestFlight |
| 2 | **5.1.1(v) Account deletion**, including **revoking Sign in with Apple tokens** | ⚠️ Deletion exists and revocation is coded. Revocation only works once Firebase has the Sign in with Apple key | Owner: create the key (Certificates, IDs & Profiles → Keys → + → Sign in with Apple → App ID `com.snoutbook.app`) and keep the `.p8` with the signing files; a session then sets team ID, key ID and key in Firebase Auth → Apple. Then run the deletion check (Phase 1.1) once per sign-in method |
| 3 | **2.1 App completeness.** The reviewer must be able to scan | 🔴 Blocked: the AI service has been down since GCP billing closed ([BUG-042](../../07-tracking/bugs.md)) | Pick a new host (Azure for Students, HF PRO, …) and point `defaultAiBaseUrlFor(prod)` at it |
| 4 | **1.2 User-generated content** (comments on dog profiles, public dog profiles) | ⚠️ Built on PR #8, not deployed: report comments and dog profiles, block, delete-own, an on-device word filter, rules agreed before a first comment with the contact email in them ([ADR-0021](../../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md)) | Deploy rules, indexes and the build together. Someone checks `reports/` daily (Apple expects action within 24 h) |
| 5 | **5.1.1 / 5.1.2 Privacy policy + App Privacy labels** | ⚠️ Policy rewritten 2026-11-16 (Sign in with Apple, comments, map, Grievance Officer, retention), not yet published; labels updated in [data-declarations.md](data-declarations.md). **No in-app link to the policy yet** ([launch-compliance](launch-compliance.md) row 4) | Add Privacy + Terms links to Settings (code). Copy `site/` to `pawid-site` when the map ships. Enter the labels in App Store Connect |
| 6 | **Age rating.** Apple's 2025 questionnaire (4+ / 9+ / 13+ / 16+ / 18+; 12+ no longer exists) | 👤 [data-declarations.md](data-declarations.md#content-rating-questionnaire) updated (12+ removed) | Answer the new questionnaire honestly: comments from strangers, public dog locations and map pins. Expect **13+** or higher; if the 18+ rule is kept ([launch-compliance](launch-compliance.md) row 21), pick the highest rating offered |
| 7 | **EU Digital Services Act** trader status | ❓ Owner decision | Declare trader (contact details shown publicly in the EU) or non-trader, or leave the EU out of availability |
| 8 | **Export compliance** | ✅ `ITSAppUsesNonExemptEncryption = false` in Info.plist; build 71 needed no questions | — |
| 9 | **Privacy manifest, SDK signatures, Xcode 26 SDK** | ✅ `PrivacyInfo.xcprivacy` is in the bundle (CI checks), and CI builds on Xcode 26 | Raise the deployment target to iOS 15 before April 2027 (upload warning 90068) |
| 10 | **Listing:** 6.9" iPhone screenshots, description, keywords, support + privacy URLs, review notes, demo account | ⏳ The app is iPhone-only (`TARGETED_DEVICE_FAMILY = 1`), so no iPad screenshots. Copy is in [listing-copy.md](listing-copy.md) | Take screenshots after the planned UI redesign. The review notes must explain how to scan with a library photo |

## Rejections this app is specifically exposed to

Ranked by how likely they are here, not by how common they are in general.

**Guideline 5.1.1(v) — account deletion.** The single most-cited rejection for apps with sign-in. The route exists at Settings → Delete my account; the risk is it failing on a live account for a reason the fakes never exercised. Phase 1.4 is the mitigation.

**Guideline 2.1 — App Completeness.** A reviewer who cannot get a scan to produce anything marks the app incomplete. Demo account plus explicit instructions, per Phase 5.

**Guideline 5.1.2 / privacy strings.** Yours are already written in human sentences rather than boilerplate, which is the usual failure. The location string in particular explains *why* coarse location is taken — keep it that way.

**Guideline 2.3 — Accurate Metadata.** This is where Snoutbook's honesty discipline pays. The listing must not promise recognition accuracy the system has not demonstrated. `field-v1` does not exist; every accuracy number measured so far comes from web photos of Western pedigree dogs, not Indian street dogs. Do not put a percentage in the description.

**Guideline 1.4.1 / 5.1.1 — safety.** An app about approaching stray animals invites a health-and-safety question. The safety notice in Settings (rabies, when to leave a dog alone, "not veterinary advice") is the answer to it, and is deliberately kept — it is why it survived when the testing banner was removed.

---

## The honest position

The M-level truth is that the [roadmap](../../05-planning/roadmap.md) puts store work in **M5** and the project is at **M1**. M2's kill-or-commit AI gate has not been passed, and [R-004](../../07-tracking/risks.md) — can these embeddings actually separate two similar Indian street dogs? — is unresolved by measurement on real Indian street dogs.

None of that stops a **TestFlight** release, and TestFlight with real users in the actual environment is the fastest way to resolve R-004 honestly.

What it argues against is a *public* launch on the current evidence. Phases 0–4 are worth doing now regardless: the membership takes days, the prod backend is needed either way, and the deletion verification is owed. Phase 6 is the one that deserves a deliberate decision rather than momentum.

# App Store Runbook — iOS, first submission

> **Purpose:** The ordered sequence that takes PawID from this repo to a live App Store listing — every console click, every command, and the specific rejections this app is exposed to.
> **Class:** Stable (procedure) · **Status:** Active
> **Up:** [Store Submission Pack](README.md) · **Related:** [Release Checklist](../release-checklist.md) (the *gate*) · [Listing Copy](listing-copy.md) (the *words*) · [Data Declarations](data-declarations.md) (the *forms*) · [Release Signing](release-signing.md) (the *keys*)

This is the **how**. What to paste into each field lives in [listing-copy.md](listing-copy.md) and [data-declarations.md](data-declarations.md); this document never repeats them, it says *when* to open them.

Verified against the repo on **2026-08-01**. Phase numbers are dependency order, not preference — Phase 3 cannot start before Phase 0 has cleared Apple's queue.

---

## Where the project actually stands

Green, measured today, not remembered:

| | |
|---|---|
| Flutter tests | 116/116 pass |
| `flutter analyze lib test integration_test test_driver` | no issues |
| AI service | 108 pytest pass · `ruff` clean · `mypy` clean on 30 files |
| Deployed pipeline | `/v1/healthz` → `cascade-ssdlite-frcnn-v1` + `dinov2-s-v2`, `indexSize: 22`, `2026-07-e` |
| iOS bundle | `com.pawid.pawid`, display name `PawID`, deployment target 13.0, iPhone-only |
| Privacy manifest | `PrivacyInfo.xcprivacy` present in the built bundle |
| Export compliance | `ITSAppUsesNonExemptEncryption=false` — no per-upload question |
| Permission strings | camera / photos / when-in-use location, all written in plain words |
| Account deletion | built and reachable at Settings → Delete my account |
| Screenshots | 8 real ones at 1320 × 2868 (6.9") in `assets/screenshots/` |

**The build is not what is blocking you.** Five things are, and they are listed in Phase 0.

---

## Phase 0 — the long-lead item, today

### 0.1 Buy the Apple Developer Program membership · **only you can do this**

<https://developer.apple.com/programs/enroll> — US$99/year.

Choose **Individual**, not Organization, unless PawID is already a registered company. Organization enrolment requires a D-U-N-S number and takes one to three *weeks*; Individual is usually approved in 24–48 hours, sometimes same-day. Enrol with the Apple ID `viraajrandhawa27@gmail.com` — that account already holds the Development certificate and team `CHU4DVSB5W`, so everything downstream lines up without a migration.

Nothing else in this runbook can complete until this clears. Start it before reading further.

> Individual enrolment publishes under your **legal personal name** on the store listing. If PawID should appear under a brand, that is an Organization enrolment and a different (longer) timeline — decide now, because changing it later means a new account.

### 0.2 Answer Q-002 — is "PawID" the name you are shipping?

[Q-002](../../07-tracking/open-questions.md) is still open and the trademark is unchecked. The App Store name, the bundle ID `com.pawid.pawid`, and the keystore's `CN=PawID` all bake it in. A bundle ID **can never be changed or reused** after the first upload. Search the [Indian trademark registry](https://tmrsearch.ipindia.gov.in/tmrpublicsearch/) and the App Store for "PawID" before Phase 2.

### 0.3 Publish the privacy policy at a public URL

[privacy-policy.md](privacy-policy.md) is written but carries three placeholders: `[CONTACT EMAIL]`, `[ENTITY]`, and the deletion route. Fill them, then publish. GitHub Pages on a small public repo is free and sufficient; the URL must resolve for an anonymous visitor — App Review checks it, and a 404 is a rejection.

### 0.4 Stand up a production backend · *engineering, can run in parallel*

Today the app is compiled against `pawid-ai-dev` in **`pawid-app-dev2`**. Shipping that to the App Store means every real user writes into the disposable dev project.

`pawid-app-prod2` exists with a Firestore database in `asia-south1`, and that is all — Cloud Run is not enabled on it, and there is no `app/lib/firebase_options_prod.dart`. See Phase 1.

### 0.5 Verify account deletion on a real throwaway account

[F014-T4](../../05-planning/features/F-014-account-management.md). The flow has passed against fakes and the emulator and has **never been run against a live account**. App Review tests this specifically under Guideline 5.1.1(v), and this project has twice declared something done from code review and been wrong. See Phase 1.4.

---

## Phase 1 — production infrastructure

Do this while Apple processes the enrolment.

### 1.1 Provision `pawid-app-prod2`

```bash
gcloud services enable run.googleapis.com artifactregistry.googleapis.com \
  cloudbuild.googleapis.com --project=pawid-app-prod2

firebase use prod
firebase deploy --only firestore:rules,firestore:indexes,storage
```

Then seed `breeds` and spot-check it — an empty `breeds` collection makes every dog profile read as unknown.

### 1.2 Deploy the AI service to prod

```bash
cd ai-service
gcloud builds submit --project=pawid-app-prod2 --tag \
  asia-south1-docker.pkg.dev/pawid-app-prod2/pawid/pawid-ai:$(git rev-parse --short HEAD)
```

Deploy with **`--max-instances 1`**. This is not a cost tweak: [BUG-010](../../07-tracking/bugs.md) leaves the FAISS index process-local, and a single instance is what makes today's design correct. Raising it silently splits the gallery.

Confirm `/v1/healthz` returns the same `modelIds` and `pipelineVersion` as dev before going further.

### 1.3 Generate `firebase_options_prod.dart`

```bash
cd app
flutterfire configure --project=pawid-app-prod2 \
  --out=lib/firebase_options_prod.dart --ios-bundle-id=com.pawid.pawid
```

Then wire the `AppEnv.prod` branch in `lib/core/env/app_env.dart` — the enum and the seam already exist; only the options selection is missing.

### 1.4 Run the deletion verification against prod

On a real device, against the prod project, with a throwaway account: register a dog, post a message, delete the account, then confirm **all five**:

1. Sign-in with those credentials is impossible
2. No `users/{uid}` document survives
3. The dog's profile reads "Registered by a neighbor"
4. The message body survives, unattributed
5. The dog's photos are gone from Storage

Log the outcome in the devlog. Anything less and the F014-T4 checkbox stays open.

### 1.5 Close BUG-032, or decide to ship with it open

[BUG-032](../../07-tracking/bugs.md) is the one substantive product risk left: a scan card named a dog the service never ranked. Observed once in sixteen, never reproduced, mechanism unestablished. A *confident wrong identification* is [R-001](../../07-tracking/risks.md) — the single outcome this product cannot have.

The next step is instrumentation, not more scanning: log the resolved `dogId` alongside the rendered name and re-run the loop until it recurs. The leading hypothesis is the scan screen retaining the previous result while a new request is in flight, which is a small fix if confirmed.

Shipping to TestFlight with it open is defensible. Shipping to the public store with it open is a decision to write down, not one to drift into.

---

## Phase 2 — identifiers and signing (needs Phase 0.1 approved)

### 2.1 Register the App ID

<https://developer.apple.com/account/resources/identifiers> → **+** → App IDs → App.

- Description: `PawID`
- Bundle ID: **Explicit** → `com.pawid.pawid`
- Capabilities: leave everything off. PawID uses no push, no HealthKit, no App Groups. Google Sign-In needs no entitlement — only the URL scheme already in `Info.plist`.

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

The Android upload keystore at `~/.pawid-keys/pawid-upload.jks` is outside the repo and **losing it means PawID can never be updated under `com.pawid.pawid` on Play** — no support ticket recovers it. Copy it and `app/android/key.properties` to encrypted offline storage before the first upload, not after.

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
  --dart-define=AI_BASE_URL=https://<prod-service>.run.app
```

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
3. Install through the TestFlight app on a real iPhone and run the whole loop: create account → introduce a friend → scan → meet → delete account
4. Only then add External Testers, which requires a Beta App Review (~24h) and a filled-in "What to Test"

This is also where the [Release Checklist](../release-checklist.md) § 4 device sweep happens — fresh install, permission denial, airplane mode, cold start.

---

## Phase 5 — the App Store Connect record

<https://appstoreconnect.apple.com> → Apps → **+** → New App. Platform iOS, bundle ID `com.pawid.pawid`, SKU `pawid-ios-001`.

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

## Rejections this app is specifically exposed to

Ranked by how likely they are here, not by how common they are in general.

**Guideline 5.1.1(v) — account deletion.** The single most-cited rejection for apps with sign-in. The route exists at Settings → Delete my account; the risk is it failing on a live account for a reason the fakes never exercised. Phase 1.4 is the mitigation.

**Guideline 2.1 — App Completeness.** A reviewer who cannot get a scan to produce anything marks the app incomplete. Demo account plus explicit instructions, per Phase 5.

**Guideline 5.1.2 / privacy strings.** Yours are already written in human sentences rather than boilerplate, which is the usual failure. The location string in particular explains *why* coarse location is taken — keep it that way.

**Guideline 2.3 — Accurate Metadata.** This is where PawID's honesty discipline pays. The listing must not promise recognition accuracy the system has not demonstrated. `field-v1` does not exist; every accuracy number measured so far comes from web photos of Western pedigree dogs, not Indian street dogs. Do not put a percentage in the description.

**Guideline 1.4.1 / 5.1.1 — safety.** An app about approaching stray animals invites a health-and-safety question. The safety notice in Settings (rabies, when to leave a dog alone, "not veterinary advice") is the answer to it, and is deliberately kept — it is why it survived when the testing banner was removed.

---

## The honest position

The M-level truth is that the [roadmap](../../05-planning/roadmap.md) puts store work in **M5** and the project is at **M1**. M2's kill-or-commit AI gate has not been passed, and [R-004](../../07-tracking/risks.md) — can these embeddings actually separate two similar Indian street dogs? — is unresolved by measurement on real Indian street dogs.

None of that stops a **TestFlight** release, and TestFlight with real users in the actual environment is the fastest way to resolve R-004 honestly.

What it argues against is a *public* launch on the current evidence. Phases 0–4 are worth doing now regardless: the membership takes days, the prod backend is needed either way, and the deletion verification is owed. Phase 6 is the one that deserves a deliberate decision rather than momentum.

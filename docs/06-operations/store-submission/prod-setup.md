# Production Environment — what exists, and how it was built

> **Purpose:** The state of `pawid-app-prod2` and the prod AI service: what is provisioned, the exact commands that provisioned it, and how to verify each piece is still true.
> **Class:** Stable (procedure + current state) · **Status:** Active
> **Up:** [Store Submission Pack](README.md) · **Related:** [App Store Runbook](app-store-runbook.md) · [Owner Tasks](owner-tasks.md) · [Deployment](../deployment.md) · [Environments & Secrets](../../04-engineering/environments-and-secrets.md)

Built 2026-08-01. Before that date `pawid-app-prod2` held one empty Firestore database and nothing else, and **every build including release ran against `pawid-app-dev2`** — the `AppEnv.prod` seam existed but selected nothing.

## Identifiers

| | Dev | Prod |
|---|---|---|
| Firebase project | `pawid-app-dev2` | `pawid-app-prod2` |
| Project number | 176910634345 | 91690328901 |
| Firestore | `asia-south1` | `asia-south1` |
| Storage bucket | `pawid-app-dev2.firebasestorage.app` | `pawid-app-prod2.firebasestorage.app` (`ASIA-SOUTH1`) |
| iOS app id (`com.snoutbook.app`, 2026-11-13) | `1:176910634345:ios:569e0bf4823655876641f8` | `1:91690328901:ios:e8434abbe97757c6c4d42c` |
| Android app id | `1:176910634345:android:ebb8def30d96c3ad6641f8` | `1:91690328901:android:df04f5886c60fbb5c4d42c` |
| Bundle / package | iOS `com.snoutbook.app` · Android `com.snoutbook.app` (was `com.pawid.pawid` until 2026-12-18) | iOS `com.snoutbook.app` · Android `com.snoutbook.app` |
| Billing account | `016F74-DD03A4-AD60CC` | `016F74-DD03A4-AD60CC` (linked 2026-08-01) |

Client API keys live in `app/lib/firebase_options.dart` and `app/lib/firebase_options_prod.dart`. They are public by design — a Firebase client key identifies a project, it does not authorize anything. Access is decided by `firestore.rules` and `storage.rules`, which is why those are the audited artefacts.

## What is provisioned

- ✅ **Billing** linked to `016F74-DD03A4-AD60CC` (the same account as dev)
- ✅ **APIs**: Cloud Run, Artifact Registry, Cloud Build, Firestore, Firebase Storage, Identity Toolkit, Firebase Rules, Billing Budgets
- ✅ **Firestore rules + indexes** deployed from the repo
- ✅ **Storage bucket** created in `ASIA-SOUTH1` with `storage.rules` deployed
- ✅ **Firebase Auth initialized**, with **Anonymous**, **Email/Password** and **Google** enabled (Google added by the owner 2026-08-01; the other two headless — see below)
- ✅ **Android SHA-1 and SHA-256** of the upload key registered on the prod Android app
- ✅ **Artifact Registry** repo `pawid` in `asia-south1`
- ✅ **`firebase_options_prod.dart`** written, and `main.dart` now selects it off `--dart-define=ENV`
- ✅ **iOS prod redirect URL scheme** added to `Info.plist` (`app-1-91690328901-ios-e8434abbe97757c6c4d42c`)
- ✅ **AI service** at `https://pawid-ai-91690328901.asia-south1.run.app`, revision `pawid-ai-00001-tqd`, image `…/pawid-ai:d01933e`, `--max-instances 1`, auth enforced (no token → 401)
- ✅ **`chatRooms` seeded** — 13 rooms, same set as dev (`tools/seed_chat_rooms.js --rest`)
- ✅ **Budget alert** — ₹1,300/month (≈US$15, the [costs.md](../costs.md) budget) scoped to the prod project, alerting at 50 / 90 / 100 %. The billing account is denominated in **INR**; a USD budget request fails with a bare `INVALID_ARGUMENT` that names nothing

## What is not, and why

**Nothing.** As of 2026-08-01 this table is empty — the last two entries, `chatRooms` seeding and the Google Sign-In provider, are both done and both listed above.

**Google Sign-In** was enabled by the owner on 2026-08-01 and verified working on the iPhone 12 against prod. Verify it without a device:

```bash
curl -s -X POST "https://identitytoolkit.googleapis.com/v1/accounts:createAuthUri?key=AIzaSyAsravQ6o4VqLtfEmp_Sh5kAHxjfMOD56U" \
  -H "Content-Type: application/json" \
  -d '{"providerId":"google.com","continueUri":"https://pawid-app-prod2.firebaseapp.com/__/auth/handler"}'
```

An `authUri` containing a `client_id` means it is on; `OPERATION_NOT_ALLOWED : The identity provider configuration is not found.` means it is off. That one call is the difference between knowing and guessing — the app reports this state as a generic "Something went wrong signing in" ([BUG-038](../../07-tracking/bugs.md)), so the console is not observable from the phone.

Enabling it minted the prod OAuth clients and prompted downloads of `GoogleService-Info.plist` / `google-services.json`. **Do not add those to the app.** Firebase is configured from `firebase_options_prod.dart` selected by `--dart-define=ENV`; a static config file in the iOS bundle pins one project and defeats that. Their values were diffed against the Dart config and matched.



`breeds` deliberately needs **no** seeding: [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) ships breed knowledge as a bundled asset (`app/assets/breeds/breed_knowledge.json`), read through `rootBundle`. The [Release Checklist](../release-checklist.md)'s "`breeds` seeded and spot-checked" line predates that ADR.

## How it was built

Reproducible against a fresh project. Every command below was actually run.

```bash
# 1. Billing — without it, Cloud Run / Artifact Registry / Cloud Build /
#    Storage / Identity Platform all refuse with UREQ_PROJECT_BILLING_NOT_FOUND
gcloud billing projects link pawid-app-prod2 \
  --billing-account=016F74-DD03A4-AD60CC

# 2. APIs
gcloud services enable run.googleapis.com artifactregistry.googleapis.com \
  cloudbuild.googleapis.com firestore.googleapis.com \
  firebasestorage.googleapis.com identitytoolkit.googleapis.com \
  firebaserules.googleapis.com billingbudgets.googleapis.com \
  --project=pawid-app-prod2

# 3. Firestore rules + indexes
firebase deploy --only firestore:rules,firestore:indexes --project pawid-app-prod2

# 4. Storage bucket, then its rules. `firebase deploy --only storage` fails with
#    "Firebase Storage has not been set up" until the bucket exists, and the
#    console's "Get started" button is the documented route — this is the API
#    behind it, which works headless.
TOKEN=$(gcloud auth print-access-token)
curl -X POST \
  "https://firebasestorage.googleapis.com/v1beta/projects/pawid-app-prod2/defaultBucket" \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"location":"asia-south1"}'
firebase deploy --only storage --project pawid-app-prod2

# 5. Auth. GET .../config returns CONFIGURATION_NOT_FOUND until initializeAuth
#    has run, and initializeAuth itself needs billing.
curl -X POST \
  "https://identitytoolkit.googleapis.com/v2/projects/pawid-app-prod2/identityPlatform:initializeAuth" \
  -H "Authorization: Bearer $TOKEN" -d '{}'
curl -X PATCH \
  "https://identitytoolkit.googleapis.com/admin/v2/projects/pawid-app-prod2/config?updateMask=signIn.anonymous.enabled,signIn.email.enabled,signIn.email.passwordRequired" \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"signIn":{"anonymous":{"enabled":true},"email":{"enabled":true,"passwordRequired":true}}}'

# 6. Android signing fingerprints (Google Sign-In on Android needs these)
firebase apps:android:sha:create <ANDROID_APP_ID> <SHA1> --project pawid-app-prod2
firebase apps:android:sha:create <ANDROID_APP_ID> <SHA256> --project pawid-app-prod2

# 7. Budget alert. NOTE the currency: this billing account is INR, and a USD
#    budget fails with a bare INVALID_ARGUMENT naming no field.
curl -X POST \
  "https://billingbudgets.googleapis.com/v1/billingAccounts/<ACCOUNT>/budgets" \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"displayName":"Snoutbook prod monthly",
       "budgetFilter":{"projects":["projects/91690328901"]},
       "amount":{"specifiedAmount":{"currencyCode":"INR","units":"1300"}},
       "thresholdRules":[{"thresholdPercent":0.5},{"thresholdPercent":0.9},
                         {"thresholdPercent":1.0}]}'

# 8. AI service image
gcloud artifacts repositories create pawid --repository-format=docker \
  --location=asia-south1 --project=pawid-app-prod2
cd ai-service && gcloud builds submit --project=pawid-app-prod2 \
  --region=asia-south1 \
  --tag asia-south1-docker.pkg.dev/pawid-app-prod2/pawid/pawid-ai:$(git rev-parse --short HEAD)

# 9. Deploy it. Env mirrors dev exactly except ENV/project/bucket, so a
#    prod-vs-dev difference in behaviour is never a config difference.
gcloud run deploy pawid-ai --project=pawid-app-prod2 --region=asia-south1 \
  --image=asia-south1-docker.pkg.dev/pawid-app-prod2/pawid/pawid-ai:<SHA> \
  --allow-unauthenticated --max-instances=1 --cpu=2 --memory=4Gi \
  --timeout=300 --cpu-boost \
  --set-env-vars="ENV=prod,FIREBASE_PROJECT_ID=pawid-app-prod2,\
FIREBASE_STORAGE_BUCKET=pawid-app-prod2.firebasestorage.app,\
STUB_PIPELINE=false,AUTH_ENABLED=true,\
ACTIVE_DETECTOR=cascade-ssdlite-frcnn-v1,ACTIVE_EMBEDDER=dinov2-s-v2,\
ACTIVE_BREED=breed-imagenet-dogclasses-v1,PIPELINE_VERSION=2026-07-e"
```

`--allow-unauthenticated` is correct here and does **not** mean unauthenticated: it lets Cloud Run's own IAM layer pass the request through so the *app's* Firebase-token check (`AUTH_ENABLED=true`) is the thing deciding. Verified on prod — no token and a bogus token both return **401**.

### `--max-instances 1` is load-bearing

The prod Cloud Run service is deployed with `--max-instances 1`. This is **not** a cost tweak. [BUG-010](../../07-tracking/bugs.md): the FAISS index is process-local and rebuilt at container start, so under multiple instances a dog registered against one is invisible to scans served by the others — which presents as *flaky recognition*, the symptom most likely to be blamed on the embedder. A single instance is what makes today's design correct. Raising it requires the shared-index work and the ADR-0007 amendment that does not yet exist.

## Verifying prod is still healthy

```bash
# Service, models, gallery size — all three must match what you deployed
curl -s https://pawid-ai-91690328901.asia-south1.run.app/v1/healthz | python3 -m json.tool

# Auth providers
TOKEN=$(gcloud auth print-access-token)
curl -s "https://identitytoolkit.googleapis.com/admin/v2/projects/pawid-app-prod2/config" \
  -H "Authorization: Bearer $TOKEN" | python3 -c "import json,sys; print(json.load(sys.stdin)['signIn'])"

# Rules actually deployed (not just present in the repo)
firebase deploy --only firestore:rules --project pawid-app-prod2 --dry-run
```

## Building the app against prod

```bash
cd app
flutter build ipa --release \
  --dart-define=ENV=prod \
  --dart-define=AI_BASE_URL=https://pawid-ai-91690328901.asia-south1.run.app
```

`ENV` selects the Firebase project **and** the AI service, from one define — true since [BUG-033](../../07-tracking/bugs.md) was fixed, and *not* true for the few hours before it, which is what BUG-033 was. `AI_BASE_URL` is now an override, not a requirement. `AppEnv.fromName` resolves anything unrecognised — including a typo like `production` or `PROD` — to **dev**, so a mistyped define lands on the disposable project rather than on prod. `test/env_firebase_selection_test.dart` pins that, and pins that the two projects are genuinely different (the copy-paste failure a single-project assertion would miss).

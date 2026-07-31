# Devlog 2026-07-31-001: Store readiness, and a detector that cannot see black dogs

> **Purpose:** Records development session 001 of 2026-07-31.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [BUG-029](../bugs.md) · [Store Submission Pack](../../06-operations/store-submission/README.md) · [Release Checklist](../../06-operations/release-checklist.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-31 |
| **Session objective** | Take PawID from "works on a dev device" to "submittable": run every suite, prove recognition on photographs the system has never seen, and produce the store paperwork |
| **Landed as** | Fast-forward on `main` (pulled 7 commits at start — `96e6535` → `94cc1df`) |
| **Time spent** | ~4h |
| **Overall project progress** | M0 done (`v0.0.1`); M1 code-complete; M2 machinery complete but **its exit gate is now in doubt** (see BUG-029). 1 of 6 milestones done |
| **Confidence level** | **High** on everything measured — the gates, the builds, and the recognition numbers are all things that were run, not read. **The session's headline finding is negative**, and it is the trustworthy part of the entry. **Store submission is blocked on five independent things**, two of which need the owner's money and cannot be closed from this repo |

## The request, and the honest answer to it

The session was asked for a finished app, fully tested, submitted-ready for both stores, with every asset needed for the listings. Most of that was done. **Submission itself is not possible from this machine**, and no amount of work in the repo changes that:

- The Mac holds **one** signing identity, `Apple Development: viraajrandhawa27@gmail.com (4WM477A9G6)`. A Development certificate cannot sign an App Store build. That needs an **Apple Distribution** certificate, which needs a paid Apple Developer Program membership (US$99/yr) on team `CHU4DVSB5W`.
- There is no Google Play Developer account (US$25) and no app record on either console.

Both are purchases against the owner's identity. Everything that *could* be done ahead of them was done, and is listed below.

## The finding that matters: [BUG-029](../bugs.md)

The session was also asked to register test dogs from internet photographs and confirm that scanning them produces matches. Doing that properly needed something the project has never had: **multiple photographs of the same individual dog**. A dog photo the system has already seen proves nothing.

Wikimedia Commons has categories for individually-named dogs, which is exactly that. Built a 126-photo set (`scripts/fetch_eval_dogs.py`), deliberately adversarial:

- **Champ, Major, Commander** — three German Shepherds
- **Bo, Sunny** — two black Portuguese Water Dogs
- **Barney** — black Scottish Terrier · **Buddy** — chocolate Labrador
- **40 Indian pariah dogs** as gallery distractors — the actual target population

Then ran the real `RealPipeline` with production model ids over it (`scripts/crossphoto_eval.py`): enrol 3 photos per dog, scan every held-out photo.

### The recognition core is sound

**Top-1 accuracy on photographs the system had never seen: 16/17 (94.1%)** against a 31-dog gallery, rising to **22/23 (95.7%)** with the better detector against 37 dogs. The single confusion was Commander→Champ at 0.713 — two German Shepherds, which is the honest hard case. Buddy went 9/9. This is the first cross-photo evidence on this project at more than single-dog scale, and it is good news.

### The detector is not

**Every one of the 32 photographs of the three black-coated dogs failed detection.** Not "scored low" — `NO_DOG_DETECTED`. Sunny could not be *registered* at all: all ten photos rejected, so no threshold anywhere downstream could have saved it. Barney: 11 of 11 rejected, including one captioned *playing in the snow* — maximum possible contrast.

Overall, `ssdlite-mnv3-v1` **rejected 50 of 67 held-out photos (75%) before ranking ever happened.**

Swapping to `fasterrcnn-mnv3-v1` on the identical set: all seven dogs enrol, rejections fall 50 → 42, top-1 rises to 95.7%, and Bo gets its first successful identification at **0.981**.

This **widens [BUG-027](../bugs.md)** — filed 2026-07-28 as "blind to *resting* dogs" from nine photographs — into something worse and more specific. It is not a pose problem. It is a **coat-colour** problem, and a large share of Indian community dogs are dark-coated. Filed at **S1**: a systematic blind spot on the target population is the core loop failing, not a feature degrading.

**Deliberately not fixed here.** Changing the detector changes bounding boxes → the gate's crop → every embedding — the exact BUG-007/BUG-008 mechanism. Flipping `ACTIVE_DETECTOR` alone would silently stop every already-registered dog from matching. It needs deploy → full re-embed → verify, in that order, and it wants doing **before** real users register dogs. The backfill also needs application-default credentials, which this machine does not have.

> The general lesson, again: nine hand-picked photographs said "resting dogs". A hundred and twenty-six said "black dogs, and three quarters of everything". This is the third time on this project that measuring at scale has moved a finding by an order of magnitude.

## Tasks completed

### Every suite run

| Suite | Result |
|---|---|
| `flutter analyze lib` | clean |
| `flutter test` | **111/111** |
| `ai-service` `pytest` | **103/103** |
| `ai-service` `ruff` + `ruff format` + `mypy` | clean (30 source files) |
| Rules emulator (`tools/`) | **79/79** — the Mac-owed item from the last dashboard, now run |
| Live service `/v1/healthz` | `ok`, `indexSize: 10`, `pipelineVersion: 2026-07-c` |
| iOS release build | `Runner.app`, 48.7 MB |

### Release blockers fixed

- **Android was signing release builds with the debug key** (`signingConfig = signingConfigs.getByName("debug")`, the stock Flutter TODO). Play permanently rejects debug-signed uploads. Replaced with a real release config reading a gitignored `key.properties`, falling back to debug only when that file is absent so local `--release` runs still work. Generated a PKCS12 upload keystore at `~/.pawid-keys/pawid-upload.jks`, outside the repo. **It exists on one machine and is not backed up — see [release-signing.md](../../06-operations/store-submission/release-signing.md).**
- **No iOS privacy manifest.** Apple requires `PrivacyInfo.xcprivacy` to submit. Written, declaring the six data types PawID actually collects and the one required-reason API it calls (`UserDefaults`/`CA92.1` for `shared_preferences`), and wired into the Runner target in `project.pbxproj`.
- **Stock Flutter app icons on both platforms** — a rejection on Apple's side and a flag on Google's. `tools/make_icons.py` draws a paw whose pad carries fingerprint ridges, in the app's own honey/cream palette, and emits all 15 iOS sizes (flattened to opaque — App Store Connect rejects any alpha channel), 5 Android densities, adaptive-icon layers, and the 1024 store asset.
- **Metadata:** pubspec description was still `"A new Flutter project."`; `CFBundleName`/`CFBundleDisplayName` disagreed (`pawid`/`Pawid`) — both now `PawID`; added `ITSAppUsesNonExemptEncryption=false` so App Store Connect stops asking export compliance on every upload.

### Store paperwork written

New pack at [`docs/06-operations/store-submission/`](../../06-operations/store-submission/README.md): listing copy for both stores with every character limit checked, a full privacy policy, Play Data Safety + Apple Privacy Nutrition Label answers, content-rating and permission justifications, App Review notes, screenshot specs, and the signing runbook. All drafted **from what the code does**, cross-checked against [Security § privacy commitments](../../02-architecture/security.md#privacy-commitments).

### Repo defects fixed on the way

- **`scripts/smoke_pipeline.py` was broken** — it still called the pre-[BUG-009](../bugs.md) three-argument `index_photo(dog_id, photo_id, storage_path)`, and the documented invocation died with a `TypeError` before touching a model. The same shape as the `backfill_embeddings.py` import bug found 2026-07-26: a safety net nobody had pulled. Fixed and re-run — `PASS`, self-ID top-1, band `high`.
- Two evaluation scripts promoted into `ai-service/scripts/`: `fetch_eval_dogs.py` and `crossphoto_eval.py`. The latter is the shape `field-v1`'s bake-off takes, and it is not a substitute for it — web photos of mostly Western pedigree dogs answer a different question than Indian street dogs do.

## Decisions

- **Did not swap the detector**, despite having the strongest evidence yet that it should be. Sequencing (deploy → re-embed → verify) matters more than speed here, and half of it cannot be done without ADC on this machine. Recorded in [BUG-029](../bugs.md) rather than half-applied.
- **Did not generate screenshots.** They must come from a release build of a product whose core recognition path is under an open S1; shipping honest screenshots of a scan flow that rejects three quarters of photos would mean re-shooting them immediately after the detector fix.
- **Kept R8/minification off** for Android release. It shrinks the bundle, but I cannot device-test the result from here, and a reflection-related Firebase breakage that only appears in release is exactly the kind of bug this project has been bitten by.

## Environment notes (for the next session on this Mac)

- **No Android SDK was installed.** Added `android-commandlinetools` + platform-tools/build-tools 35/platform 35 to `~/Library/Android/sdk`.
- **Java 26 (Homebrew `openjdk`) is too new for Gradle 9.1** and fails the build with a version-compatibility error. Installed `openjdk@21`; Android builds need `JAVA_HOME=/opt/homebrew/opt/openjdk@21`.
- **`KMP_DUPLICATE_LIB_OK=TRUE` is required** to run torch and faiss in one process on macOS — each links its own OpenMP runtime and the second aborts. Any local script touching both needs it.
- Running `python scripts/…` from `ai-service/` needs `PYTHONPATH=.`.

## Open questions raised

Nothing new, but four existing ones are now **actively blocking** rather than merely open, and all four are the owner's to answer: [Q-002](../open-questions.md) (is "PawID" the release name? trademark unchecked — a rename is cheap until screenshots exist, and screenshots are the next asset due), Q-005 (deletion/dispute semantics), Q-006 (scan-photo retention consent wording, which the privacy policy currently states a position on), Q-007 (iOS-first, Android-first, or both).

## Next session should

1. **Decide [BUG-029](../bugs.md).** It is S1 and it gates whether the product works for a large share of its target population. The swap is sequenced: deploy the service with `ACTIVE_DETECTOR=fasterrcnn-mnv3-v1` → run `backfill_embeddings.py` (needs `gcloud auth application-default login`) → re-verify `indexSize` and a real scan. Do it before real users register dogs.
2. **Build [F-014](../../05-planning/features/F-014-account-management.md) account deletion.** It is a hard policy requirement on *both* stores and is entirely unimplemented — no settings screen exists. The deletion sequence is already fully specified in [Security § data deletion](../../02-architecture/security.md#data-deletion); it needs building, not designing.
3. **Buy the two developer accounts** if store submission is genuinely the goal — nothing else unblocks an upload.
4. Add the `breedLabel` case to the rules suite. It ran 79/79 green today and, as the last dashboard warned, has **no `breedLabel` case at all** — green means the old access table still holds, not that the new field is validated.

# TestFlight without a Mac — the CI path

> **Purpose:** How an iOS build of Snoutbook gets from this repo to TestFlight now that no Mac exists: signing material made through the App Store Connect API, the build on a GitHub-hosted macOS runner.
> **Class:** Stable (procedure) · **Status:** Active (written 2026-11-13; first run pending)
> **Up:** [Store Submission Pack](README.md) · **Related:** [App Store Runbook](app-store-runbook.md) (replaces its Phases 2.2 and 3) · [Owner Tasks](owner-tasks.md) · [Release Signing](release-signing.md)

The [App Store runbook](app-store-runbook.md) was written for a Mac: Xcode creates the certificate (Phase 2.2) and builds and uploads (Phase 3). The Mac went on 2026-08-01. This page replaces those two phases. The rest of the runbook still applies: Phase 0 (name, policy, deletion check), Phase 2.1 (App ID), Phase 4 (TestFlight), Phase 5 (store record) and Phase 6 (submit).

| Piece | Where | What it does |
|---|---|---|
| `tools/asc_signing.py` | any machine with Python (`pyjwt`, `cryptography`) | `check` / `setup` / `builds` against the App Store Connect API. `setup` registers the bundle ID, creates an **Apple Distribution** certificate from a key generated locally, and creates the App Store profile `Snoutbook App Store` |
| `.github/workflows/ios-testflight.yml` | GitHub Actions, `macos-26` | `checks` (analyze + test, Linux) runs on PRs and on `main`. `testflight` runs **only when started by hand**: it installs the signing material, switches the Runner target to manual signing *on the runner only*, runs `flutter build ipa`, checks the IPA, and uploads it with `altool` |

## One-time setup

1. **App Store Connect API key** (owner, ~2 min). App Store Connect → Users and Access → **Integrations** → App Store Connect API → **Team Keys** → +. Use the **Admin** role, because creating certificates needs it. Note the **Key ID** and **Issuer ID**, and download `AuthKey_<KEYID>.p8`. **Apple lets you download it once.** Keep it with the other signing files (below).
2. **Run `setup`** from the machine that holds the key:
   ```bash
   export ASC_KEY_ID=… ASC_ISSUER_ID=… ASC_KEY_PATH=~/.config/pawid-signing/AuthKey_….p8
   python3 tools/asc_signing.py check     # key works? what already exists?
   python3 tools/asc_signing.py setup     # bundle ID + certificate + profile
   ```
   It prints the **team ID** read from the new certificate. If that ID is not `CHU4DVSB5W` (the personal team's ID in `project.pbxproj`), the paid team has a different ID. CI overrides the team on the runner anyway, so the pbxproj value only affects local builds.
3. **Create the app record** (owner; the API cannot create apps). App Store Connect → Apps → **+** → New App: iOS, name `Snoutbook`, bundle ID `com.snoutbook.app` (it appears in the list after step 2), SKU `pawid-ios-001`. This is [runbook Phase 5](app-store-runbook.md#phase-5--the-app-store-connect-record)'s first line; the rest of Phase 5 can wait until after TestFlight.
4. **Repository secrets.** On a *personal-account* repo only the owner can set these, at Settings → Secrets and variables → Actions:

   | Secret | Value |
   |---|---|
   | `ASC_KEY_ID` | Key ID |
   | `ASC_ISSUER_ID` | Issuer ID |
   | `ASC_KEY_P8` | full text of `AuthKey_<KEYID>.p8`, including the BEGIN/END lines |
   | `APPLE_TEAM_ID` | printed by `setup` (also in `team-id`) |
   | `IOS_PROFILE_NAME` | `Snoutbook App Store` |
   | `IOS_DIST_P12_BASE64` | `base64 -w0 pawid-distribution.p12` |
   | `IOS_DIST_P12_PASSWORD` | contents of `pawid-distribution.p12.password` |
   | `IOS_PROFILE_BASE64` | `base64 -w0 pawid-appstore.mobileprovision` |

   The other option is to log the owner's GitHub account into `gh` on the machine that ran `setup`, so a session can run `gh secret set … --repo ViraajRandhawa/PawID < file`. Values then never pass through a chat.
5. **Back up `~/.config/pawid-signing/`** to encrypted offline storage. Losing the iOS files is recoverable, unlike the Android keystore: revoke the certificate and re-run `setup --force`. But the `.p8` cannot be downloaded again, and a lost one means making a new key and updating three secrets.

## Every build

GitHub → Actions → **iOS TestFlight** → Run workflow → `env: prod`, `upload: on`.

- **Build number** = `run_number × 10 + run_attempt`. It always grows, and a re-run never reuses a number (a rejected upload burns its number for good). The marketing version still comes from `pubspec.yaml` (`1.0.0`).
- **The run fails on purpose** if any secret is missing, if Xcode is older than 26 (App Store Connect has refused older SDKs since 2026-04-28), if the IPA has the wrong bundle ID or build number, lacks `PrivacyInfo.xcprivacy`, is not signed by *Apple Distribution*, or lacks the prod Google redirect scheme ([BUG-003](../../07-tracking/bugs.md)).
- The IPA is kept as a run artifact for 14 days.
- After the upload, processing takes 10–60 minutes. Then: `python3 tools/asc_signing.py builds`, or App Store Connect → TestFlight. Continue with [runbook Phase 4](app-store-runbook.md#phase-4--testflight-before-the-store).

**Cost.** The repo is private, so macOS minutes bill at 10×. A run is roughly 15–25 runner minutes, so a free plan's monthly allowance covers about ten builds. That is why `testflight` never runs on push.

## What this path does not cover

- **Device debugging.** No Mac means no `flutter run` on an iPhone and no `devicectl` console. TestFlight builds are the only way onto a device. A native crash ([BUG-003](../../07-tracking/bugs.md)'s shape) can only be read from TestFlight crash reports (App Store Connect → TestFlight → Crashes) or from the tester's Settings → Privacy → Analytics Data.
- **Certificate expiry.** The distribution certificate and profile last one year. Re-run `setup --force` before they expire, then update `IOS_DIST_P12_*` and `IOS_PROFILE_BASE64`.

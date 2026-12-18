# Developer Onboarding

> **Purpose:** Takes a developer from a blank Windows machine to running the app, the AI service, and their first productive session.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Environments & Secrets](environments-and-secrets.md) · [Session Workflow](../00-meta/session-workflow.md) · [Repository Structure](repository-structure.md)

Written for a **two-machine setup**: code and the static gates run on **Windows 11** (the day-to-day dev box); the app is primarily built and device-tested on **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)). Android is a supported secondary target — a quick emulator smoke from Windows, not the acceptance surface. Expect ~2–3 hours end-to-end the first time. If any step here is wrong or stale, fixing this document is part of your onboarding.

## 1. Understand what you're joining (30 min, no installs)

Read in order: [Vision](../01-product/vision.md) → [Scope V1](../01-product/scope-v1.md) → [Architecture Overview](../02-architecture/overview.md) → [Dashboard](../07-tracking/dashboard.md) → latest [devlog](../07-tracking/devlog/README.md). Skim the [Glossary](../00-meta/glossary.md). That's the whole project in your head; everything else is lookup ([INDEX](../INDEX.md)).

## 2. Toolchain

| Tool | Where | Notes |
|---|---|---|
| Git + a GitHub account with repo access | Windows | — |
| Flutter SDK (stable channel) | Windows **and** Mac | `flutter doctor` green on each; on Windows it installs cleanly via `scoop install flutter` |
| Python 3.11 | Windows | `py -3.11` may be **absent** even when 3.11 is installed — use the 3.11 `python` directly or `uv` (see snags) |
| Firebase CLI (`npm i -g firebase-tools`) + FlutterFire CLI (`dart pub global activate flutterfire_cli`) | Windows | login: `firebase login`; FlutterFire installs to `%LOCALAPPDATA%\Pub\Cache\bin` (add to PATH) |
| Android Studio + a Pixel-class AVD (API 34+) | Windows | **optional** — quick Android smoke of the dev flavor; not the acceptance surface |
| Google Cloud CLI (`gcloud`) | Windows | needed from M2 (Cloud Run deploys) |
| **Mac with Xcode + CocoaPods** | Mac | the primary build/test station ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); needed from M1's camera work |
| **A physical iPhone** (developer mode on) + an Apple Developer account | Mac | primary device testing — camera (scan, nose macro) is validated here on real iOS hardware |

## 3. Repository & access

```powershell
git clone <repo-url> Snoutbook ; cd Snoutbook
```

Access you need granted (ask the project owner): Firebase `pawid-app-dev2` project (Editor), and — for local AI-service runs — a `pawid-app-dev2` service-account key JSON. Save it **outside the repo** (e.g. `%USERPROFILE%\keys\pawid-app-dev2.json`); it must never be committed ([Environments & Secrets](environments-and-secrets.md#secrets-rules)).

## 4. Run the app (once `app/` exists — F-001)

**Primary — iOS on the Mac** (real-device testing, [ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)):

```bash
cd app
flutter pub get
open ios/Runner.xcworkspace          # first time only: set the signing Team in Xcode
flutter run --dart-define=ENV=dev    # iPhone connected & trusted
```

**Secondary — Android emulator smoke on Windows** (fast inner-loop check):

```powershell
cd app
flutter pub get
flutter run --dart-define=ENV=dev        # Android emulator or USB device
```

Expected (either path): app boots to sign-in against `pawid-app-dev2`; create a throwaway account (dev data is disposable). A physical iPhone reaches a locally-run AI service over the LAN by the Windows box's IP (not `localhost`, not the Android-emulator `10.0.2.2`) — see [Environments & Secrets](environments-and-secrets.md#configuration-inventory).

## 5. Run the AI service (once `ai-service/` exists — F-001/F-007)

```powershell
cd ai-service
python -m venv .venv ; .\.venv\Scripts\Activate.ps1   # a Python 3.11 interpreter; `py -3.11` may be absent (see snags)
pip install -r requirements.txt          # skeleton = FastAPI only; CPU torch wheels + model weights arrive with the M2 pipeline
copy .env.example .env                   # defaults run as-is; edit GOOGLE_APPLICATION_CREDENTIALS / FIREBASE_PROJECT_ID for Firebase later
uvicorn app.main:app --reload
```

Expected: `GET http://localhost:8000/v1/healthz` → `{"status":"ok", "indexSize": …}`. The Android emulator reaches this service at `http://10.0.2.2:8000`.

## 6. Verify the toolchain gates

```powershell
cd app ; flutter analyze ; flutter test
cd ..\ai-service ; ruff check . ; pytest -m "not slow"
```

All green = your machine can enforce the [Definition of Done](../00-meta/templates/template-feature.md).

## 7. Your first session

Follow [Session Workflow](../00-meta/session-workflow.md) §1 literally (AI-assisted sessions get this automatically via `CLAUDE.md`). Pick the dashboard's top next-action. Work small. Run the session-end protocol even if the session was tiny — the protocol *is* the project's memory, and skipping it is how solo projects rot.

## Common Windows snags

| Symptom | Fix |
|---|---|
| `py -3.11` → "No suitable Python runtime found" (only 3.14 registered) | 3.11 is still installed — create the venv with the 3.11 `python` directly, or `uv venv .venv --python 3.11 --seed`; the `py` launcher isn't required |
| `flutter` not found right after `scoop install flutter` | open a **new** terminal so the updated PATH loads (scoop adds `~\scoop\apps\flutter\current\bin`) |
| `flutterfire` installed but not found | add `%LOCALAPPDATA%\Pub\Cache\bin` to PATH, or call it by full path |
| `flutter doctor` Android licenses | `flutter doctor --android-licenses`, accept all |
| Android emulator can't reach local service | use `10.0.2.2`, not `localhost`; check Windows Firewall prompt for Python |
| `pip install torch` pulls GPU wheels (huge) | use the CPU index URL pinned in `requirements.txt` ([Dependencies](dependencies.md#ai-service)) |
| PowerShell venv activation blocked | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` |
| USB device not detected | phone: enable file transfer + trust; `adb devices` to verify |

## Linux / agent-container snags (walked 2026-07-17)

The full §4–6 loop (minus device runs) works on a bare Linux container — used by remote AI sessions and any future CI.

| Symptom | Fix |
|---|---|
| Flutter tarball extracted but every command fails with `dubious ownership in repository at '/opt/flutter'` | `git config --global --add safe.directory /opt/flutter` (the SDK is a git checkout; running as root trips git's ownership check) |
| Firestore **emulator** wanted for `npm run test:rules` | Needs a JDK (`java` 11+) + `firebase-tools` (a devDependency in `tools/` — plain `npm install` gets it); first run downloads the emulator jar to `~/.cache/firebase/emulators` |
| `dart run` of a scratch script outside the package can't resolve `package:` imports | Run it from inside `app/` (it uses that package config), or make it a `flutter test` file |

## Common iOS / Mac snags (from M1)

| Symptom | Fix |
|---|---|
| `flutter run` on iPhone → signing error | open `ios/Runner.xcworkspace` in Xcode, set a Team under Signing & Capabilities (needs the Apple Developer account) |
| Physical iPhone can't reach the local AI service | point `AI_BASE_URL` at the Windows dev box's LAN IP (`http://<win-ip>:8000`), not `localhost`/`10.0.2.2`; both devices on the same network; allow port 8000 through Windows Firewall |
| CocoaPods out of date on first iOS build | `sudo gem install cocoapods` then `pod repo update` |
| `gcloud`/`firebase` "installed & logged in" per a past session's notes, but a fresh shell can't find them | **Don't trust that claim without checking** (confirmed 2026-07-25: neither was actually present, via Spotlight + `brew list`). Install fresh: `brew install --cask google-cloud-sdk` (adds `gcloud`/`gsutil`/`bq` to `/opt/homebrew/bin`) and `brew install firebase-cli`. Then authenticate interactively (browser login, can't be scripted): `gcloud auth login`, `gcloud config set project pawid-app-dev2`, `firebase login`. Verify with `gcloud auth list` / `firebase login:list` |
| Redeploying the AI service to Cloud Run (config/code change) | From `ai-service/`: `gcloud builds submit --project pawid-app-dev2 --tag asia-south1-docker.pkg.dev/pawid-app-dev2/pawid/ai-service:<tag> .` then `gcloud run deploy pawid-ai-dev --project pawid-app-dev2 --region asia-south1 --image asia-south1-docker.pkg.dev/pawid-app-dev2/pawid/ai-service:<tag>`. **A source-code fix is not live until this runs** — Cloud Run serves a built image, not the repo (bit BUG-004 twice already). Verify with `curl https://pawid-ai-dev-176910634345.asia-south1.run.app/v1/healthz` |
| Need to run `ai-service` tests, linters, or the ML scripts on the Mac | The system Python is 3.14, which has no torch wheels. `brew install python@3.12`, then from `ai-service/`: `/opt/homebrew/bin/python3.12 -m venv .venv && .venv/bin/pip install -r requirements.txt -r requirements-dev.txt -r requirements-ml.txt torch torchvision`. Gitignored, ~2 GB. Worth it: it is what turned "the AI feels bad" into a measured root cause in one session (BUG-008) |
| `npm run test:rules` → "Unable to locate a Java Runtime" | The Firestore emulator needs a JDK. **`brew install --cask temurin` fails without an interactive sudo password** — use the formula instead: `brew install openjdk`, then `export PATH="/opt/homebrew/opt/openjdk/bin:$PATH"` in the shell that runs the suite |
| `python scripts/<name>.py` in `ai-service/` → `ModuleNotFoundError: No module named 'app'` | Only `scripts/` lands on `sys.path`, not the service root. The scripts now insert it themselves; if you add a new one, copy that two-line preamble or run with `PYTHONPATH=.` |
| `backfill_embeddings.py` → Firebase credential errors | It uses the Admin SDK, which needs application-default credentials — a *separate* login from `gcloud auth login`. Run `gcloud auth application-default login` once. Required after any embedder swap, since the boot rebuild only loads vectors matching the active `embeddingModelId` (a swapped-but-not-backfilled service reports `indexSize: 0` and matches nothing) |
| `flutter run --release`: no Dart `print()`/exception output reaches the terminal, and Google Sign-In-style native crashes show nothing either | Release mode doesn't keep the VM service attached, so Dart-level output never streams back — this isn't a bug, it's how release builds work. For live Dart visibility (print statements, uncaught exceptions), run **debug mode** instead (drop `--release`) and watch the same terminal. For **native** (Swift/Obj-C) crashes specifically, `--release`'s console is *also* silent, but `xcrun devicectl device process launch --device <udid> --console --terminate-existing <bundle-id>` catches those regardless of build mode (find `<udid>` via `xcrun devicectl list devices`; bundle id is `com.snoutbook.app`) |
| `flutter run` (debug mode) on a physical iPhone hangs forever at "Installing and launching..." | A stuck lldb attach from a previous debug session not detaching cleanly (symptom: white screen on device, or `ps aux \| grep lldb` shows a long-lived `xcrun devicectl device process launch --start-stopped --console ...` + `lldb` pair). Kill and retry: `pkill -9 -f "xcrun devicectl device process launch"; pkill -9 -f "devicectl device install"; pkill -9 -f "Xcode.app/Contents/Developer/usr/bin/lldb"`, then re-run. If it recurs repeatedly, prefer `--release` for general use and reach for debug mode only when you specifically need Dart console output |

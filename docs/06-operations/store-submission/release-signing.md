# Release Signing

> **Purpose:** Where the signing material lives, how a signed build is produced on each platform, and what happens if a key is lost.
> **Class:** Stable · **Status:** Active
> **Up:** [Store Submission](README.md) · **Related:** [Deployment](../deployment.md) · [Security § secrets inventory](../../02-architecture/security.md#secrets-inventory)

## Android

### What exists (created 2026-07-31)

| Thing | Where | Notes |
|---|---|---|
| Upload keystore | `~/.pawid-keys/pawid-upload.jks` | PKCS12, RSA 4096, valid ~27 years, alias `pawid-upload` |
| Keystore credentials | `app/android/key.properties` | **Gitignored.** Holds the store/key password and the absolute path to the keystore |

`app/android/app/build.gradle.kts` reads `key.properties` and signs `release` with it. **If `key.properties` is absent** — a fresh clone, CI, the Windows box — the release build falls back to the *debug* key so `flutter run --release` still works locally.

> ⚠️ **That fallback must never be uploaded.** Play permanently rejects debug-signed artifacts. Before any upload, confirm the signature (below). This fallback is what the previous `signingConfig = signingConfigs.getByName("debug")` did unconditionally — the bug this replaced.

### 🔴 Back the keystore up, now

**The keystore and its password are not in the repo and exist on exactly one machine.** Lose them before enrolling in Play App Signing and the app can never be updated under this package name — the only remedy is a new listing, losing every install and review.

1. Copy `~/.pawid-keys/pawid-upload.jks` **and** `app/android/key.properties` to a password manager or encrypted backup.
2. Do not commit either. Do not email them.
3. **Enrol in Play App Signing at first upload.** Google then holds the *app* signing key and this file becomes only the *upload* key — which Google can reset if lost. That single checkbox converts an unrecoverable loss into a support ticket.

### Build a signed bundle

```bash
export ANDROID_HOME="$HOME/Library/Android/sdk"
export PATH="/opt/homebrew/opt/openjdk/bin:$PATH"

cd app
flutter build appbundle --release \
  --dart-define=ENV=prod \
  --dart-define=AI_BASE_URL=https://<prod-ai-service-url>
```

`AI_BASE_URL` has **no default** ([app_env.dart](../../../app/lib/core/env/app_env.dart)). Omit it and the AI silently does nothing: breed suggestions never appear and scans fail with "No AI service configured", which looks exactly like the feature being broken.

Output: `app/build/app/outputs/bundle/release/app-release.aab`

### Verify the signature before uploading

```bash
# Should print CN=PawID …, NOT "CN=Android Debug"
unzip -p app/build/app/outputs/bundle/release/app-release.aab META-INF/*.RSA \
  | keytool -printcert
```

Also confirm no fine-location permission crept in:

```bash
"$ANDROID_HOME"/build-tools/35.0.0/aapt2 dump permissions \
  app/build/app/outputs/bundle/release/app-release.aab | grep -i location
# expect ACCESS_COARSE_LOCATION only
```

## iOS

### Current state — blocked

The Mac holds exactly one signing identity:

```
Apple Development: viraajrandhawa27@gmail.com (4WM477A9G6)      team CHU4DVSB5W
```

An **Apple Development** certificate signs builds for devices you own. It **cannot** produce an App Store submission. That needs an **Apple Distribution** certificate and an App Store provisioning profile, both of which require a paid **Apple Developer Program** membership (US$99/year) on team `CHU4DVSB5W`.

This is the one blocker in this document that cannot be solved from the repo. Until the membership exists there is no way to generate the certificate, so no `.ipa` can be produced and nothing can be uploaded.

### What already works

```bash
cd app
flutter build ios --release --no-codesign \
  --dart-define=ENV=dev \
  --dart-define=AI_BASE_URL=https://pawid-ai-dev-176910634345.asia-south1.run.app
```

Verified 2026-07-31: `Runner.app`, 48.7 MB. This compiles and links the exact release binary — it just isn't signed for distribution.

### Once the membership exists

1. In Xcode → Settings → Accounts, sign in and let Xcode create the Apple Distribution certificate.
2. Register the bundle ID `com.pawid.pawid` on developer.apple.com (it is already set in the project).
3. Create the app record in App Store Connect.
4. Build and upload:

```bash
cd app
flutter build ipa --release \
  --dart-define=ENV=prod \
  --dart-define=AI_BASE_URL=https://<prod-ai-service-url>

xcrun altool --upload-app -f build/ios/ipa/*.ipa -t ios \
  --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>
```

Prefer an App Store Connect **API key** over an Apple ID + app-specific password; it does not expire on password change and is what CI would use later.

### Verify before uploading

```bash
codesign -dv --verbose=4 build/ios/iphoneos/Runner.app   # expect Apple Distribution
unzip -l build/ios/ipa/*.ipa | grep -i PrivacyInfo       # manifest must be present
```

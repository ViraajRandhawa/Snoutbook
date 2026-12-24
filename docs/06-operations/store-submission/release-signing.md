# Release Signing

> **Purpose:** Where the signing material lives, how a signed build is produced on each platform, and what happens if a key is lost.
> **Class:** Stable · **Status:** Active
> **Up:** [Store Submission](README.md) · **Related:** [Deployment](../deployment.md) · [Security § secrets inventory](../../02-architecture/security.md#secrets-inventory)

## Android

### What exists (2026-11-25: generated on berry, signed in CI)

The upload key is now made and kept on berry, and release builds are signed by GitHub Actions (`.github/workflows/android-release.yml`), so no laptop holds anything a release needs. Nothing had been uploaded to Play yet, so replacing the 2026-08-01 Windows key cost nothing; that key is **retired** (never use it for Play). Its SHA-1 `33:2A:05:…` stays registered on `pawid-app-prod2`, inert.

| Thing | Where | Notes |
|---|---|---|
| Upload keystore | berry `~/.config/pawid-signing/snoutbook-upload.jks` (mode 600) | PKCS12, RSA 4096, SHA384withRSA, alias `snoutbook-upload`, `CN=Snoutbook upload key, O=Snoutbook, C=IN`, valid to **2054-04-12**. Generated with `keytool` in a throwaway container, no network |
| Its password | berry `~/.config/pawid-signing/snoutbook-upload.jks.password` (mode 600) | Store and key password are the same (PKCS12) |
| CI copies | repo secrets `ANDROID_UPLOAD_KEYSTORE_BASE64`, `ANDROID_UPLOAD_STORE_PASSWORD`, `ANDROID_UPLOAD_KEY_PASSWORD`, `ANDROID_UPLOAD_KEY_ALIAS` | Set with `gh secret set … < file`; never printed. GitHub cannot give them back, so they are not a backup |
| Offsite copy | Drive, encrypted: `berry-crypt:signing-keys/pawid/` (keystore + password file) | Copied 2026-11-25 and checked with `rclone cryptcheck`. Also covered by berry's weekly encrypted backup (`berry backup` tars all of `~/.config`; `ops/backup-offsite.sh` uploads it). Restore needs the berry-crypt passphrase (`/etc/berry/backup-crypt.pass`) |

Upload key fingerprints (register on the dev2 Android app for Google sign-in in CI-signed builds that are installed outside Play):

```
SHA-1   70:F3:0F:FA:22:E9:F5:38:D1:59:E0:78:59:76:65:25:15:B2:11:67
SHA-256 BD:DE:17:9E:70:2F:14:8D:CF:67:09:5C:32:7F:07:F9:4D:14:A6:72:D9:53:49:FB:F7:22:56:9B:B8:CE:2F:0F
```

`app/android/app/build.gradle.kts` reads `app/android/key.properties` (gitignored) and signs `release` with it; CI writes that file from the secrets and deletes it after the build. **If it is absent** (a PR or `main` build, a fresh clone) the release build falls back to the *debug* key. Only a run started by hand reads the upload key (since 2026-12-24); it needs the `release` environment's approval, stops if the secrets are missing, and fails if the bundle comes out debug-signed.

> ⚠️ **A debug-signed build must never be uploaded.** Play rejects it permanently.

**Losing the key.** Enrol in Play App Signing at the first upload (the default for new apps). Google then holds the app signing key, and this one is only the upload key, which Play support can reset. Without that, losing it after the first upload would mean the app can never be updated under `com.snoutbook.app`.

### 🔴 Play App Signing changes which fingerprint your users carry

With Play App Signing on, Google **re-signs** the bundle before shipping it. Everything installed from Play is signed by the *app signing* key, not the upload key — so Firebase, which only trusts fingerprints it has been told about, rejects Google Sign-In for every Play install while working perfectly in your local release build.

After the first upload, take the app-signing SHA-1 **and** SHA-256 from Play Console → *Test and release → Setup → App integrity → App signing* and register both:

```bash
firebase apps:android:sha:create \
  1:91690328901:android:df04f5886c60fbb5c4d42c <sha-no-colons> --project pawid-app-prod2
```

> Pass the fingerprint **without colons**. The colon-separated form fails for SHA-1 with a misleading `Creating Android SHA certificate undefined…` error, while the same form succeeds for SHA-256 — measured 2026-08-01, not inferred.

Full sequence and the rest of the Play submission: [play-store-runbook.md](play-store-runbook.md).

### Build a signed bundle

Actions → **Android release** → *Run workflow* (env `dev` for the test builds on dev2, `prod` once prod has a backend). The run checks package, versionCode, targetSdk ≥ 36, permissions, 16 KB alignment and the signer, and keeps the AAB and APK as an artifact for 1 day. The versionCode is `run_number × 10 + attempt`, so it only grows.

The Windows build steps below are history: a local build signs with whatever `key.properties` that machine has, and only the berry key above may go to Play.


```powershell
# history (2026-08-01, Windows key, retired)
$env:JAVA_HOME  = "C:\Program Files\Android\Android Studio\jbr"
$env:PATH       = "$env:JAVA_HOME\bin;" + $env:PATH
$env:ANDROID_HOME = "C:\Users\Viraaj\AppData\Local\Android\sdk"

cd C:\Users\Viraaj\Downloads\DogScanning\app
flutter build appbundle --release --dart-define=ENV=prod
```

There is no JDK on `PATH` on this machine; Android Studio's bundled JBR (21.0.10) is the one that works, and `keytool` comes from the same place.

`AI_BASE_URL` is an **override, not a requirement** — `ENV=prod` selects the prod Firebase project *and* the prod AI service from one define ([app_env.dart](../../../app/lib/core/env/app_env.dart)). Passing `ENV` without `AI_BASE_URL` used to produce a half-switched environment that wrote real data and then failed every scan ([BUG-033](../../07-tracking/bugs.md)); it no longer can.

Output: `app/build/app/outputs/bundle/release/app-release.aab` — **58.6 MB** as built on 2026-08-01.

### Verify the signature before uploading

`aapt2 dump` does **not** read an `.aab` ("could not identify format of APK") — it only understands APKs. Read the certificate out of the bundle directly:

```powershell
Add-Type -AssemblyName System.IO.Compression.FileSystem
$aab = "app\build\app\outputs\bundle\release\app-release.aab"
$zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $aab))
$e = $zip.Entries | Where-Object { $_.FullName -match '^META-INF/.*\.RSA$' } | Select-Object -First 1
[System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, "$env:TEMP\c.rsa", $true); $zip.Dispose()
keytool -printcert -file "$env:TEMP\c.rsa" | Select-String "Owner:|SHA1:"
```

**Expect `Owner: CN=Snoutbook upload key, …`, not `CN=Android Debug`.** (CI checks this on every run.)

For permissions, read the merged manifest the build already produced rather than the bundle:

```powershell
$m = Get-ChildItem app\build\app\intermediates\merged_manifest\release\ -Recurse -Filter AndroidManifest.xml |
     Select-Object -First 1
([xml](Get-Content $m.FullName -Raw)).manifest.'uses-permission' |
  ForEach-Object { $_.GetAttribute("name", "http://schemas.android.com/apk/res/android") }
```

Verified 2026-08-01: `ACCESS_COARSE_LOCATION`, `CAMERA`, `INTERNET`, `ACCESS_NETWORK_STATE`, `WRITE_EXTERNAL_STORAGE` (maxSdk 28), `READ_EXTERNAL_STORAGE`, plus two Google/Flutter internals. **No** `ACCESS_FINE_LOCATION`, **no** `RECORD_AUDIO`, **no** background location. `minSdk 24`, `targetSdk 36`.

### Toolchain notes for this machine

`flutter doctor` reported the Android toolchain broken until 2026-08-01: **cmdline-tools was absent and no SDK licences were accepted.** That also made `flutter build appbundle` exit 1 at the very end with *"Release app bundle failed to strip debug symbols from native libraries"* — after Gradle had already succeeded and written a valid `.aab`, which is a confusing place to fail. Installing cmdline-tools into `%ANDROID_HOME%\cmdline-tools\latest` and running `sdkmanager --licenses` fixed both.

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
2. Register the bundle ID `com.snoutbook.app` on developer.apple.com (done 2026-11-13 by `tools/asc_signing.py setup`).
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

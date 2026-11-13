# Release Signing

> **Purpose:** Where the signing material lives, how a signed build is produced on each platform, and what happens if a key is lost.
> **Class:** Stable · **Status:** Active
> **Up:** [Store Submission](README.md) · **Related:** [Deployment](../deployment.md) · [Security § secrets inventory](../../02-architecture/security.md#secrets-inventory)

## Android

### What exists (regenerated 2026-08-01 on Windows)

> **The 2026-07-31 keystore is gone.** It lived only in `~/.pawid-keys/` on the Mac, was never backed up, and the Mac is no longer available (`be29365` "No more mac"). A replacement was generated on the Windows box on 2026-08-01.
>
> **That was safe only because nothing had ever been uploaded to Play.** Before the first upload an upload key is disposable — after it, the key is fixed for the life of the package name. This is the last moment at which losing it costs nothing, and it is exactly the loss [§ back it up](#-back-the-keystore-up-now) is about.

| Thing | Where | Notes |
|---|---|---|
| Upload keystore | `C:\Users\Viraaj\.pawid-keys\pawid-upload.jks` | PKCS12, RSA 4096, SHA384withRSA, valid to **2053-12-17**, alias `pawid-upload`, `CN=PawID` |
| Keystore credentials | `app/android/key.properties` | **Gitignored** (`app/android/.gitignore:12`, verified). Holds the store/key password and the absolute path |

Fingerprints, now registered on `pawid-app-prod2`:

```
SHA-1   33:2A:05:64:D5:D2:CF:14:AD:18:03:EB:96:8B:6F:A2:46:C4:0E:F6
SHA-256 5C:33:9E:3E:68:6D:39:CA:F8:67:04:98:72:8A:B5:57:FF:E4:73:3B:FE:0F:46:84:25:D2:43:BC:3F:2C:A2:A2
```

> The **dead** key's fingerprints (`FA:C7:39:7B…` / `10:53:6A:CC…`) are still registered on the prod Android app. They are inert — no build can ever carry them again — and were left in place rather than deleted, since removing them gains nothing and would be irreversible if the Mac ever resurfaces. Ignore them; do not copy them into anything.

`app/android/app/build.gradle.kts` reads `key.properties` and signs `release` with it. **If `key.properties` is absent** — a fresh clone, CI, a new machine — the release build falls back to the *debug* key so `flutter run --release` still works locally.

> ⚠️ **That fallback must never be uploaded.** Play permanently rejects debug-signed artifacts. Before any upload, confirm the signature (below). This fallback is what the previous `signingConfig = signingConfigs.getByName("debug")` did unconditionally — the bug this replaced.

### 🔴 Back the keystore up, now

**The keystore and its password are not in the repo and exist on exactly one machine.** This has already happened once on this project, which is why the section above exists. Lose them *after* the first upload and the app can never be updated under this package name.

1. Copy `C:\Users\Viraaj\.pawid-keys\pawid-upload.jks` **and** `app/android/key.properties` to a password manager or encrypted backup. Attach the `.jks` to the password entry so the passwords travel with the file.
2. Do not commit either. Do not email them.
3. **Enrol in Play App Signing at first upload.** Google then holds the *app* signing key and this file becomes only the *upload* key — which Google can reset if lost. That single checkbox converts an unrecoverable loss into a support ticket.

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

```powershell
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

**Expect `Owner: CN=PawID …`, not `CN=Android Debug`.**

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

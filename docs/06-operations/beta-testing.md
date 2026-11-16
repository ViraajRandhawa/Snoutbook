# Beta Testing Guide

> **Purpose:** Everything a beta tester (and the owner handing them the build) needs: how to install, what to test, what is and isn't validated yet, and how to report what they find.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Deployment](deployment.md) · [Known Limitations](../07-tracking/known-limitations.md) · [Scope V1](../01-product/scope-v1.md)

## What this beta is

Snoutbook gives dogs — especially Indian community dogs — a persistent digital identity. The beta exercises the full V1 surface as it exists today: **register a dog, see the dogs you registered, scan a dog to find out whether it is already registered (real recognition), and talk to other caretakers in Paw Pack Chats.**

No account setup is needed: tapping **Get started** signs you in anonymously. Your identity persists on the device.

## Installing

**Android (primary):** side-load `app-release.apk` (~53 MB, shared directly by the owner — built from `app/` via `flutter build apk --release`). Settings → allow installs from your file manager/browser if prompted. Android 6.0+.

**iOS:** no prebuilt artifact — an iOS build must be produced on a Mac ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)). The owner builds it: see [Building for iPhone](#building-for-iphone-owner-on-a-mac) below.

## What to test (the full loop)

1. **Sign in** — tap *Get started*. You should land on Home in a second or two. A visible error with a retry button is a bug worth reporting; a silent hang is a worse one.
2. **Register a dog** — photo first (camera or gallery), then name and details. The dog should appear under **My dogs** immediately and survive an app restart.
3. **Who's this?** (scan) — point the camera at a dog, line the nose up in the reticle, hold steady; it auto-captures (a manual shutter and gallery pick are always there). **Read the result wording carefully — see below.**
4. **Paw Pack Chats** — open a room (Indies first 🐕), read the house rules (heart icon), post something kind. Then exercise the safety floor on your own message: long-press → delete (it should tombstone to "message deleted" for everyone). Long-press someone else's → report, and block — a blocked person's messages vanish from *your* view only, and they are never told.
5. **Try to break it** — airplane mode mid-flow, backgrounding during a scan, a 1000-character chat message, the same dog registered twice. Honest failure states are the goal; crashes and silent nothings are bugs.

## What's real and what isn't

Honesty is a product principle ([Principle 5](../01-product/product-principles.md#5-honest-machine-humble-claims)), so the same honesty is owed to you:

- **Scan recognition is real, and its wording is the thing to test.** The photo goes to the deployed AI service and is matched against registered dogs' embeddings — nothing is made up. *(This bullet said "demo" until 2026-08-01; it had been wrong since 2026-07-23, when `MockRecognitionService` was deleted. If you read it before then, ignore what it told you.)* The three result states are deliberately different: a confident **"We've met!"**, a hedged **"Could be…"**, and a **"Closest we know"** shrug that explicitly says the likeness is faint. **The bug worth reporting is a confident card about the wrong dog** — see [BUG-032](../07-tracking/bugs.md), which is exactly that and is open.
- **The nose reticle can't see noses.** Auto-capture fires on *hold-steady*, not nose detection. It trusts you to aim.
- **Chat, auth, dog registration, and the security rules are real** — real Firebase backend, real per-user identity, server-enforced moderation rules (verified by live probe, 22/22 checks).
- **Dog profiles are publicly readable by design** ([ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md)) — a scan match must be able to show a dog you didn't register. Chat is signed-in-only. Reports are write-only: nobody, including you, can read a filed report back.

## Reporting

Tell the owner directly (message/WhatsApp works). The gold-standard report: **what you did → what you expected → what happened**, plus a screenshot. Crashes, silent hangs, anything that feels dishonest or unsafe, and copy that made you wince are all first-class reports — so is "the room was empty and I left".

Known, accepted gaps are listed in [Known Limitations](../07-tracking/known-limitations.md) — worth a skim so you don't spend an evening re-finding them.

## Building for iPhone (owner, on a Mac)

The repo is already iOS-ready: the Firebase iOS app is registered Dart-only in `app/lib/firebase_options.dart` (`iosBundleId: com.snoutbook.app` — no `GoogleService-Info.plist` needed), camera/photo permission strings are in `Info.plist`, and the deployment target is iOS 15.0 ([ADR-0025](../02-architecture/decisions/ADR-0025-on-device-dog-check.md)). What the Mac adds is Xcode, signing, and the cable.

### One-time Mac setup (~45 min, mostly downloads)

1. **Xcode** — install from the Mac App Store (Xcode 16+). Open it once, then in Terminal:
   ```bash
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -license accept
   xcodebuild -downloadPlatform iOS   # installs the iOS simulator/runtime components
   ```
2. **CocoaPods** — `sudo gem install cocoapods` (if Ruby fights you: `brew install cocoapods`).
3. **Flutter 3.44.6 — the pinned version, not "latest"** (Firebase deps are pinned to the 2024 generation, [TD-BETA-DEPS](../07-tracking/tech-debt.md); a newer Flutter may force resolution changes we haven't gated):
   ```bash
   git clone -b 3.44.6 --depth 1 https://github.com/flutter/flutter.git ~/flutter
   echo 'export PATH="$HOME/flutter/bin:$PATH"' >> ~/.zshrc && source ~/.zshrc
   flutter doctor          # fix anything red in the "Xcode" section; ignore Android warnings
   ```
4. **Clone the repo** (it's private, so authenticate first):
   ```bash
   brew install gh && gh auth login
   gh repo clone ViraajRandhawa/PawID && cd PawID/app
   flutter pub get
   ```

### Signing (a free Apple ID is enough)

5. `open ios/Runner.xcworkspace` (the **workspace**, never the `.xcodeproj`).
6. Xcode ▸ **Settings ▸ Accounts ▸ +** ▸ sign in with your Apple ID.
7. Select **Runner** in the sidebar ▸ **Signing & Capabilities** tab ▸ tick **Automatically manage signing** ▸ **Team:** *your name (Personal Team)*.
8. If Xcode complains the bundle ID `com.snoutbook.app` can't be registered (already claimed by another team), change it — e.g. `com.snoutbook.app.<yourname>` — signing is the only thing that cares; Firebase Dart-only config does not check the bundle ID at runtime.

### iPhone prep

9. On the iPhone: **Settings ▸ Privacy & Security ▸ Developer Mode ▸ on** ▸ restart (iOS 16+; the toggle only appears after step 10's first connection on some versions — do 10, then look again).
10. Connect by cable ▸ tap **Trust This Computer** on the phone.

### Build and run

11. ```bash
    flutter devices                          # copy your iPhone's device id
    flutter run --dart-define=ENV=dev -d <device-id>
    ```
    First build is slow (CocoaPods installs the Firebase pods — if it errors, `cd ios && pod repo update && cd ..` and retry). Use `--release` instead for the tester-feel build (no debug banner, full speed) — this is also the mode that exercises hold-steady auto-capture honestly.
12. First launch will fail with "Untrusted Developer": on the iPhone, **Settings ▸ General ▸ VPN & Device Management ▸** your Apple ID **▸ Trust**, then launch again.
13. Grant the camera/photo prompts (the app's own honest copy explains why it asks).

### Free-Apple-ID caveats

- The install **expires after 7 days** — re-run `flutter run` to re-sign. A paid Apple Developer account ($99/yr) extends this to a year and unlocks TestFlight, which is the right handover path the moment there's more than one iPhone tester ([Q-007](../07-tracking/open-questions.md) owns that decision).
- Max 3 sideloaded apps per free team; no push entitlements (Snoutbook doesn't use push — [scope-v1](../01-product/scope-v1.md)).
- This produces a device run, not a distributable `.ipa` — every iPhone you want Snoutbook on has to meet the Mac and cable once.

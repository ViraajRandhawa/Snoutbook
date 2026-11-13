# 2026-11-13 · Session 001 — Audit after three months, and a TestFlight path with no Mac

> **Objective:** Audit the project after a three-month gap (last commit 2026-08-07), then prepare an iOS TestFlight release now that the Apple Developer Program membership has been approved.

**Outcome:** The audit found the core feature down in production ([BUG-042](../bugs.md), S1), one latent wrong-dog bug ([BUG-040](../bugs.md), S2) and a malformed `Info.plist` ([BUG-041](../bugs.md), fixed). A complete no-Mac release path now exists: [testflight-ci.md](../../06-operations/store-submission/testflight-ci.md), `tools/asc_signing.py` and `.github/workflows/ios-testflight.yml`. Nothing has run end to end yet, because that needs an API key and repository secrets from the owner. Worked from a new machine: a Linux arm64 box (Raspberry Pi) with no Flutter SDK. No Flutter gate was re-run locally, and the workflow's `checks` job is the first place they will run again.

---

## What was found

### The AI service is down in both environments (BUG-042)

`/v1/healthz` returns 503 from prod and 500/503 from dev in about 0.1 s. Firestore on both projects still answers. With no `gcloud` here, the cause is unknown. A fast failure on two projects at once suggests billing or the account rather than code. **TestFlight is pointless until this is fixed**: testers could register dogs but never scan them.

### The release runbook assumed a Mac that is gone

[app-store-runbook.md](../../06-operations/store-submission/app-store-runbook.md) Phases 2.2 and 3 are "let Xcode do it". Replaced, not edited around: the App Store Connect API can register the bundle ID, create a distribution certificate from a CSR generated anywhere, and create the App Store profile. Of the store steps, only the app record and the API key need the owner's browser. The build runs on GitHub's `macos-26` runners. Two choices that are easy to undo by accident:

- **Manual signing, applied only on the runner.** "Automatic" signing with an API key on CI would need a *development* certificate and a registered device just to archive. The paid team has neither, because the iPhone 12 was registered under the personal team. The workflow edits only the Runner target's Release config, using the `xcodeproj` gem, on the runner. The committed project stays Automatic.
- **Legacy PKCS#12 encoding** (SHA1/3DES) for the `.p12`. macOS `security import` cannot read the OpenSSL 3 default. Checked here: `openssl pkcs12 -info -legacy` reads the generated file.

### Smaller findings

- `Info.plist` allowed landscape on iPhone. No screen was designed or tested rotated, so it is now **portrait only**.
- **Guideline 4.8 (login services).** The app offers Google sign-in. App Review requires an equivalent privacy-preserving login (in practice, Sign in with Apple) alongside a third-party login, and the runbook's list of likely rejections does not mention it. It does not affect internal TestFlight. It should be decided before App Store submission.
- **Flutter has moved on.** Current stable is 3.50.0, and since 3.47 it deprecates `package:flutter/material.dart` for `package:material_ui`, which turns all 33 imports into analyzer infos and fails `flutter analyze`. CI is pinned to **3.44.6**, the version the project was built on. Migrating is a separate change.
- **FlutterFire is a major behind** (`firebase_core` 3.15.2 → Firebase iOS SDK 11.x). The first CI run will show whether it still builds cleanly under Xcode 26. Upgrade only if it does not.
- Unchanged, and still open from August: Android keystore backup (owner task 6), Q-002 name/trademark, [BUG-032](../bugs.md) accepted, prod's orphaned test dog *Fofo*.

## Not done, and why

- **No run of the workflow.** It needs the owner's App Store Connect API key, and the owner must set secrets: the session's GitHub account can push to the repo but cannot manage secrets on a personal-account repository.
- **BUG-040 not fixed.** It is latent until 200 active dogs and touches the core scan path, so it should get its own change with tests, not ride along with CI work.
- **ADR-0017 (iOS-first testing) still not superseded.** That is still owed from session 2026-08-01-004.

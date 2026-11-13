# Snoutbook — Privacy Policy

> **Purpose:** The public privacy policy. Both stores require this to be reachable at a public URL *before* submission, and the URL is entered in App Store Connect and the Play Console.
> **Class:** Stable (published artifact) · **Status:** Placeholders filled — needs one owner read-through and the scan-history fix below, then publishing
> **Up:** [Store Submission](README.md) · **Canonical source of the facts stated here:** [Security § privacy commitments](../../02-architecture/security.md#privacy-commitments)

---

> **Owner decisions filled 2026-08-01, operator name corrected 2026-08-07:** operator = **Viraaj Randhawa** as an individual, jurisdiction = India, contact = `viraajrandhawa27@gmail.com`, effective date = 2026-08-07 (bumped when publication slipped from 1 August). Bump it again if publication slips further.
>
> ⚠️ **The name this file carried until 2026-08-07 was wrong.** It read *Navneet Randhawa*, taken from the repo's git author rather than from the Play account — the note that flagged the mismatch ("the contact address is a different name") was correct, and the answer was that the git author, not the contact address, was the odd one out. The legal name on the Google Play Developer account is **Viraaj Randhawa**, confirmed by the owner. Play publishes that name on the listing, so a policy naming anyone else is a controller mismatch, not a typo. If this file is ever edited to name a different operator, check the Play account first.
>
> **⚠️ One statement below is not yet true of the code — resolve before publishing.** "Deleting your data" promises we delete *your scan history and scan photos*, and the collection table lists *Scan history* as data we hold. Neither is implemented: nothing writes the `scans` collection yet (F-011), and when it does, `_deleteScans` deletes from Cloud Storage, which `storage.rules` denies outright (`allow update, delete: if false`) — deletion would fail at its first step. Either land F-011 plus a Storage rule that permits a user to delete their own scan photos, or cut the two scan claims from this policy until it ships.
>
> This is written to match what the code actually does as of 2026-07-31. If the app's data behaviour changes, this file changes in the same commit. Nothing here is legal advice — if Snoutbook takes payments, adds analytics, or expands beyond a pilot, have a lawyer read it.

---

**Effective date:** 7 August 2026
**Who runs Snoutbook:** Viraaj Randhawa ("we", "us")
**Contact:** viraajrandhawa27@gmail.com

## The short version

Snoutbook gives community dogs — especially India's street dogs — a lasting identity, so a dog someone names today can be recognised by someone else tomorrow.

- **Dogs are public. People are not.** Dog profiles are visible to everyone using Snoutbook. Your personal details are not.
- We collect the **minimum** we need: an account, the photos you take of dogs, and a **rough** area (about a 5 km square) — never your precise location, and never a history of where you have been.
- **We do not track you, show you ads, or sell or share your data with data brokers.**
- You can **delete your account** from inside the app at any time.

## What we collect, and why

| What | Why | Who can see it |
|---|---|---|
| Email address | To create and secure your account (via Google Firebase Authentication or Google Sign-In) | Only you and us |
| Account ID | To link the dogs you register and the scans you make to your account | Only you and us |
| Display name | Shown as the attribution on dogs you register ("Registered by …") and next to your chat messages | Everyone using Snoutbook |
| Photos of dogs | To create a dog's profile and to recognise that dog again | Dog photos are **public**; photos you take during a scan are private to you |
| Approximate area | To tell apart look-alike dogs in different neighbourhoods | A dog's rough area is public; your scan location is never stored |
| Chat messages | To run neighbourhood "Paw Pack" chat rooms | Everyone in that room |
| Scan history | So you can look back at dogs you have met | **Private to you** |

We do **not** collect: precise/GPS location, contacts, your photo library beyond the images you pick, health data, financial data, advertising identifiers, or any tracking identifier.

## How location works — precisely

This is the part people most often get wrong about apps like this, so here it is in detail:

- If you allow location, we convert your position into a **geohash of precision 5** — a grid cell roughly **5 km across** — and keep only that cell.
- Your exact coordinates are **never stored** and never leave your device in usable form.
- The area attached to a **scan** is used only to rank candidate dogs at the moment of the scan, and is then **discarded**. It is not saved.
- We keep **no location history** for any person.
- **Photos are stripped of EXIF metadata (including any embedded GPS) on your device, before upload.**
- Location is **optional**. Decline it and everything still works; matching is slightly less precise.

## Photos

- Photos you take or choose are uploaded to Google Cloud Storage and sent to our recognition service to find the dog's face/body and produce a mathematical "fingerprint" (an embedding) used for matching.
- **Dog profile photos are public** — that is the point of the product: anyone who meets that dog should be able to recognise it.
- **Scan photos are private to you.**
- Please **photograph the dog, not people.** We ask you to fill the frame with the dog. If a person is incidentally in a photo you upload for a dog profile, that photo is public. If you upload something you shouldn't have, contact us and we will remove it.
- We may use photos submitted to Snoutbook to improve the accuracy of our dog-recognition models. We do not use them for any other purpose, and we do not sell them.

## Chat rooms

Snoutbook has neighbourhood chat rooms. Anything you post is visible to everyone in that room. Do not post personal information about yourself or anyone else. Display names are **not verified**, so treat identity in chat with the same caution as any public forum. You can delete your own messages, block other users, and report messages to us.

## Who else is involved

Snoutbook runs on **Google Firebase** and **Google Cloud** (Authentication, Firestore, Cloud Storage, Cloud Run), which process data on our behalf as our service providers. Google's handling of that data is governed by Google's own privacy terms. If you sign in with Google, Google Sign-In is used for authentication.

We use **no** analytics SDK, **no** crash-reporting SDK, **no** advertising SDK, and **no** third-party trackers.

## Deleting your data

You can delete your account from inside the app (Settings → Delete account) or by emailing `viraajrandhawa27@gmail.com`.

When you delete your account, we delete:

- your scan history and scan photos;
- your user record and your block list;
- your Google/Firebase authentication record — you can no longer sign in.

**Two things deliberately survive, and you are told this before you confirm:**

1. **Dogs you registered stay.** A dog is a community identity, not your personal content — if a dog's profile vanished when its registrant left, the neighbourhood would lose the dog. Your name is removed from it; the attribution becomes "a neighbor".
2. **The text of your chat messages stays, with your name removed.** Deleting message bodies would tear holes in other people's conversations. If you need specific messages gone, delete them yourself *before* deleting your account, or email us.

## Children

Snoutbook is not directed at children under 13 (or the minimum age in your country), and we do not knowingly collect their data. If you believe a child has created an account, email us and we will delete it.

## Security

Data is transmitted over HTTPS and stored in Google Cloud. Access to dog and user records is enforced by server-side security rules. No system is perfectly secure; Snoutbook is an early-stage product run by a small team, and you should not put anything in it you would be harmed by seeing in public.

## Your rights

Depending on where you live, you may have the right to access, correct, export, or delete your personal data, and to object to certain processing. Email `viraajrandhawa27@gmail.com` and we will respond within 30 days. You may also complain to your local data-protection authority.

## Changes

We will update this policy when the app's data behaviour changes and update the effective date. Material changes will be announced in the app.

## Contact

Viraaj Randhawa — viraajrandhawa27@gmail.com
Governing law: India

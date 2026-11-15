# Snoutbook — Privacy Policy

> **Purpose:** The public privacy policy. Both stores require it at a public URL before submission, and Apple also requires a link to it inside the app (guideline 5.1.1(i)). The published copy is [site/privacy.html](site/privacy.html), which must say the same thing.
> **Class:** Stable (published artifact) · **Status:** Rewritten 2026-11-16 by Snoutbook 5 (map, comments, Grievance Officer, DPDP, retention). Vortex ruled on 18+, the Grievance Officer and own name on 2026-11-16. Waiting for his read-through and the grievance inbox address
> **Up:** [Store Submission](README.md) · **Canonical source of the facts stated here:** [Security § privacy commitments](../../02-architecture/security.md#privacy-commitments) · the map facts are Snoutbook 6's ([ADR-0023 on `feat/dog-map`])

---

> **Notes for whoever edits this next**
>
> - **Operator:** **Viraaj Randhawa**, as an individual; jurisdiction India. The Google Play account's legal name was confirmed by the owner on 2026-08-07. Play and Apple publish it, so the policy must name the same person.
> - **Grievance Officer (IT Rules 3(2)(a)):** Viraaj Randhawa, with a dedicated inbox (Vortex's ruling, 2026-11-16). The address does not exist yet: `grievance.tbd@snoutbook.invalid` is the one placeholder, used in these docs, `site/` and the app (`kGrievanceEmail`). Replace every occurrence in one commit (`git grep -l grievance.tbd@snoutbook.invalid`) before publishing.
> - **The map section describes `feat/dog-map`.** Publish this version when the map ships, not before. Until then the live site keeps the old text, which has no map.
> - **Scan history is gone from this version.** Nothing writes `scans/` (F-011 is unbuilt). A scan photo is sent to the recognition service and not stored. If F-011 ships, add it back, and add a Storage rule that lets a person delete their own scan photos.
> - **Sign in with Apple revocation** is coded but only works once Firebase holds the Apple key ([app-store-runbook](app-store-runbook.md) compliance row 2). Fix that before publishing the sentence that says we tell Apple.
> - **"18 and over"** follows the DPDP definition of a child (Vortex's ruling, 2026-11-16). The app asks every account to confirm it once (`feat/legal-in-app`, [launch-compliance](launch-compliance.md) row 21).
> - **Change this file in the same commit as any change to what data the app collects**, and bump the effective date. Not legal advice.

---

**Effective date:** 16 November 2026 *(change to the publication date)*
**Who runs Snoutbook:** Viraaj Randhawa ("we", "us"), India
**Contact:** Viraaj Randhawa — viraajrandhawa27@gmail.com
**Grievance Officer:** Viraaj Randhawa — grievance.tbd@snoutbook.invalid

## The short version

Snoutbook gives community dogs, especially India's street dogs, a lasting identity, so a dog someone names today can be recognised by someone else tomorrow.

- **Dogs are public. People are not.** Anyone can see dog profiles. Your own details stay private, except the display name you choose.
- We collect **as little as we can**: your account, the dog photos you add, what you write, and **rough** locations. We never keep your exact location or a history of where you have been.
- **No ads, no tracking, no analytics, and we do not sell your data.**
- You can **delete your account** inside the app at any time.
- Snoutbook is for people **aged 18 and over**.

## What we collect, and why

| What | Why we need it | Who can see it | How long we keep it |
|---|---|---|---|
| **Email address** | To create your account and let you sign in (email and password, Google, or Apple). If you use "Hide my email" with Apple, we get Apple's relay address, not your real one | Only you and us | Until you delete your account |
| **Account ID** | A random code that links your dogs, comments and settings to you | Only us | Until you delete your account |
| **Display name** | Shown as "Registered by …" on dogs you add and next to your comments | Anyone who sees those dogs or comments | Until you change it or delete your account |
| **Dog photos and details** (name, notes, a place label such as "near the temple") | To make a dog's profile and to recognise the dog again | **Anyone**, even without an account | As long as the dog is on Snoutbook, even after you leave (see below) |
| **A dog's rough area** | To tell apart look-alike dogs in different places. It is a square about **5 km** across | **Anyone**, even without an account | As long as the dog is on Snoutbook |
| **Map pins** | To show where a dog can be found | Everyone signed in to Snoutbook | Street dogs: 28 days after the pin was last placed. Pets: until you turn the pin off. Details below |
| **Comments** | To show what people have said about a dog | Everyone signed in to Snoutbook | Until you delete them or your account |
| **Your block list** | To hide comments from people you blocked | Only you | Until you unblock them or delete your account |
| **Reports you send** | To review a comment or dog you reported. We keep a copy of the reported text | Only us | Up to 1 year, then deleted |
| **Technical logs** | Our cloud provider records requests to our services, which can include your IP address, to keep things running and secure | Only us and Google | About 30 days |

We do **not** collect: your exact location or location history, your contacts, photos you don't pick, health or money details, advertising IDs, or any tracking ID.

## Location, exactly

Location is **optional**. If you say no, everything still works; matching is a little less accurate and the map can't centre on you.

- **A dog's rough area.** When you register a dog, your phone turns its position into a square about **5 km** across. Only that square is saved. Your exact position never leaves the phone.
- **When you scan a dog,** the same rough square is used once, to rank which dogs to show you, and then thrown away. It is not saved.
- **Your own position on the map** is shown as a dot on your phone only. It is **never saved, sent to us, or logged.**
- **We keep no location history for anyone.**
- **Photos have their location data (EXIF, including GPS) removed on your phone before upload.**

## The map

The map shows dogs where people can find them. A dog is on the map only while its map pin exists.

- **Where the pin goes.** When you register a dog or update its pin, your phone works out a small square around where you are standing and sends **only that square**, never your exact position. The pin is drawn in the middle of the square.
  - **Street dogs:** a square about **150 m** across.
  - **Pets:** a larger box about **1.2 km by 0.6 km**, so it doesn't point to a home.
- **What a pin holds:** the square, whether the dog is a street dog or a pet, the dog's name, an optional small photo (96 pixels, location data removed), and the time it was placed. It does **not** hold your account ID, your exact position, or anything about your phone.
- **Who can see pins:** anyone signed in to Snoutbook. Only the person who registered the dog can place or change its pin.
- **Street dogs are on the map by default.** You can turn this off for any dog you registered. A street dog's pin is deleted **28 days** after it was last placed, so stale pins disappear (usually within a day of that).
- **Pets are off the map by default.** If you turn a pet's pin on, the app warns you first, because it shows roughly where the pet lives. A pet's pin stays until you turn it off.
- **A pin is deleted at once** when you turn "Show on map" off, archive the dog, change it between street dog and pet, or delete your account.
- **One thing to know:** the dog's profile says who registered it, and a pin shows when it was placed. Someone could work out that **you** were near that spot at that time. If that worries you, turn the pin off.
- **Map images** come from **OpenFreeMap**, run by Hyperknot Software Kft. (Hungary). To draw the map, your phone asks OpenFreeMap for the map images of the area you are looking at. Like any website, it sees your phone's IP address when it does. OpenFreeMap says it keeps no IP addresses in its normal logs, keeps error logs with IP addresses for 7 days, may keep IP addresses for up to 30 days during an attack, and may use Cloudflare to deliver the images. We send OpenFreeMap nothing else. Map data © OpenStreetMap contributors.

## Photos and recognition

- Photos you add to a dog are stored on Google Cloud Storage and sent to **our own recognition service**. It finds the dog in the photo and makes a "fingerprint" (a list of numbers) used to recognise the dog again.
- When you **scan** a dog, the photo is sent to the same service, compared, and **not stored**.
- The recognition service runs **open-source models on servers we control**. We do **not** send your photos or data to any outside AI company.
- **Dog profiles and their photos are public**, even to people without an account. That is the point: anyone who meets the dog should be able to recognise it.
- **Photograph the dog, not people.** If a person ends up in a dog's photo, that photo is public. If you uploaded something you shouldn't have, tell us and we will remove it.
- We may use photos added to Snoutbook to make dog recognition more accurate. We don't use them for anything else and we don't sell them.

## Comments

Anyone signed in can read the comments on a dog's profile. Don't post your own or anyone else's personal details. Display names are **not checked**, so treat them as you would on any public forum. You can delete your own comments, block people, and report comments or dog profiles to us. The [Terms of Use](site/terms.html) have the rules and what happens when they are broken.

## Who else handles your data

| Who | What they do for us | Where |
|---|---|---|
| **Google (Firebase and Google Cloud)** | Sign-in, our database, photo storage, the recognition service, technical logs. They act on our instructions under Google's own privacy terms | Database, photos and recognition: Mumbai, India. Sign-in records: Google's global servers |
| **Google Sign-In / Sign in with Apple** | Only if you choose them to sign in | Google's / Apple's servers |
| **OpenFreeMap** | Map images (see "The map") | Hungary, possibly through Cloudflare |

We use **no** analytics, crash-reporting or advertising tools, and **no** trackers. We do not sell or rent your data. We would share it with the police or a court only when Indian law requires it.

## Deleting your data

Delete your account in the app (**Settings → Delete account**) or email us at viraajrandhawa27@gmail.com.

When you delete your account, we delete:

- your map pins (first, before anything else);
- your comments (their text and your name; the dog's page shows "Comment deleted.");
- your user record and your block list;
- your sign-in record, so you can no longer sign in. If you used Sign in with Apple, we also tell Apple to cut the link.

**One thing stays, and the app tells you before you confirm:** **dogs you registered stay on Snoutbook** with their photos. A dog belongs to the neighbourhood, not to one person. Your name is removed and the dog shows "Registered by a neighbour".

Backups and logs held by Google may keep copies for a short time (logs about 30 days) before they are overwritten.

## Your rights

Under Indian law (the Digital Personal Data Protection Act 2023) and other laws that may apply to you, you can ask us to:

- **tell you** what personal data we hold about you and how we use it;
- **correct** or update it (you can change your display name in the app yourself);
- **delete** it (you can delete your account in the app yourself);
- **name someone** to act for you if you die or can't act for yourself.

You can also **complain** to us (see "Grievance Officer" below). If you are not happy with our answer, you can complain to the **Data Protection Board of India**.

Email our Grievance Officer at grievance.tbd@snoutbook.invalid. We reply within **30 days**, and every reply gives you this contact again.

## If something goes wrong

If your personal data is ever exposed by a breach, we will tell you **without delay**: what happened, what it means for you, what we are doing about it, what you can do, and who to contact. We will also report it to the Data Protection Board of India, as the law requires.

## Grievance Officer

Under the Information Technology (Intermediary Guidelines and Digital Media Ethics Code) Rules 2021, our Grievance Officer is:

**Viraaj Randhawa** — grievance.tbd@snoutbook.invalid

To complain about content on Snoutbook or about how we handle your data, email that address with the subject "Grievance". Say which dog or comment it is about (the dog's name and short ID, or a screenshot) and what is wrong. We will:

- **acknowledge** your complaint within **24 hours**;
- **resolve** it within **7 days**;
- act within **36 hours** on a request to remove content that breaks the law or our rules, and within **2 hours** on a complaint that content shows someone in a private or intimate way.

The same person answers questions about your personal data.

## Children

Snoutbook is for people **aged 18 and over**. Indian law treats anyone under 18 as a child, and we do not collect the parent's consent that the law would require. If you are under 18, please don't use Snoutbook. If we learn that someone under 18 has an account, we will delete it. If you think a child has an account, email us.

## Security

Data travels over encrypted connections (HTTPS) and is stored encrypted by Google. Server-side rules decide who can read or change each record. No system is perfectly safe. Snoutbook is a small, early project, so don't put anything in it that would hurt you if it became public.

## Changes

When the app's handling of data changes, we will update this policy and its effective date, and tell you in the app if the change matters.

## Contact

- General questions and deleting your account: Viraaj Randhawa — viraajrandhawa27@gmail.com
- Complaints and your data rights: Grievance Officer, Viraaj Randhawa — grievance.tbd@snoutbook.invalid
- Governing law: India

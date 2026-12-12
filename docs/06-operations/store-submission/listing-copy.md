# Store Listing Copy — Apple App Store & Google Play

> **Purpose:** Ready-to-paste listing text for both consoles, with every field's character limit checked.
> **Class:** Stable (published artifact) · **Status:** Active — rewritten 2026-11-27 for iOS 1.0 ([submission sheet](app-store-1.0.md))
> **Up:** [Store Submission](README.md) · **Related:** [Product Principles § 5](../../01-product/product-principles.md) · [Known Limitations](../../07-tracking/known-limitations.md)

Everything here is written against [Principle 5 — honest machine, humble claims](../../01-product/product-principles.md). Recognition on real Indian street dogs is **not yet validated** (the `field-v1` bake-off has not run), so no copy below promises that a scan will identify a dog. It says the app *tries*, and shows how sure it is. **Do not "improve" this copy by adding confidence it hasn't earned** — over-claiming here is also the fastest route to a rejection under Apple 2.3 (accurate metadata).

> **Name:** "Snoutbook" was chosen on 2026-11-13 ([Q-002](../../07-tracking/open-questions.md)) because "PawID" was taken on the App Store. A trademark search is still owed before the listing goes public.

---

## Google Play

**App name** (≤ 30 chars) — 5 used
```
Snoutbook
```

**Short description** (≤ 80 chars) — 74 used
```
Give a street dog a name that sticks. Add them once, recognise them again.
```

**Full description** (≤ 4000 chars) — 2,880 used
```
Every neighbourhood has them. The brown dog near the tea stall. The one with the notched ear who follows the kids to school. Everyone knows them. Nobody can quite keep track of them.

Snoutbook gives community dogs a page of their own.

Add a dog once (a few photos, a name, where they hang around) and that dog now exists. The next person who meets them can point their phone at them and find out who they are, who named them, and what's known about them.

WHAT YOU CAN DO

• Scan a dog. Take a photo, or pick one from your library, and Snoutbook shows you the dogs that live nearby. You say which one it is. Then see whether Snoutbook guessed the same dog.
• Play along. Your picks are counted against Snoutbook's own guesses, with a streak for the dogs you both name. Pick "none of these" and you can add the dog.
• Add a dog. A short guided flow: photos, a name, a pin on the map, and a rough breed guess you can change.
• Find dogs on the map, and plan a walk past the ones near you.
• Read a dog's page: their name, who added them, a breed guess, and practical DOs and DON'Ts with their sources, so you can see where the advice came from.
• Leave a note on a dog's page for the people who look after them.
• Climb the pack board. Every dog you add and every dog you meet counts, and the board starts again each Monday. You appear as "a neighbor" unless you choose to show your name.

HOW HONEST IT IS

Recognising one street dog from a photo is genuinely hard, and we would rather tell you that than pretend otherwise.

• You decide, not the app. Snoutbook never shows how sure it is before you pick, so its guess can't sway you.
• It only recognises dogs that somebody has already added. A dog nobody has added can't be recognised, by us or by anyone.
• It works best on clear, close photos in daylight, and worse on dark, distant or cluttered ones.

Snoutbook's guess is a guess. The person who met the dog has the last word.

YOUR PRIVACY

• Your exact location is never saved. A scan sends only a rough area of about 5 km, which isn't stored. A record of the dogs it offered, which shows roughly where you scanned, is kept for 24 hours and deleted within about a day after that. A dog's pin is saved to within about 40 m of the spot you choose, and pets stay off the map unless their owner turns their pin on.
• Location data in photos is removed on your phone before they are uploaded.
• Dogs are public. People are not. Your email is never shown to anyone.
• No ads, no trackers, no analytics. We do not sell your data.
• You can delete your account from inside the app.

A NOTE ON SAFETY

The advice in Snoutbook is general guidance, not veterinary or medical advice. Do not approach a dog that is eating, sleeping, injured or with puppies. If you are bitten or scratched, wash the wound and see a doctor; in India, go to the nearest anti-rabies clinic straight away.
```

**Category:** Lifestyle *(alternative: Social — Lifestyle fits the "know your neighbourhood" framing better)*
**Tags:** pets, community, animals
**Contact email:** `[CONTACT EMAIL]`
**Privacy policy URL:** `https://www.snoutbook.in/privacy` — see [privacy-policy.md](privacy-policy.md)

---

## Apple App Store

Paste into App Store Connect → Snoutbook → the 1.0 version page (and App Information for the fields marked *app-level*). Character counts measured 2026-11-27.

**App name** (≤ 30, *app-level*) — 9 used
```
Snoutbook
```

**Subtitle** (≤ 30, *app-level*) — 28 used
```
Know your neighbourhood dogs
```

**Promotional text** (≤ 170, changeable without review) — 135 used
```
Register a street dog once and the whole neighbourhood can recognise them again. Honest about what it knows, and about what it doesn't.
```

**Keywords** (≤ 100, comma-separated, no spaces after commas) — 95 used. Apple already indexes the name and category, so neither is repeated.
```
street dog,stray,community dog,rescue,animal,dog scan,neighbourhood,indie,pariah,feeder,dog map
```

**Description** (≤ 4000) — the same text as Play's full description above.

**What's New** — not shown for a first version; leave it empty.

| Field | Value |
|---|---|
| Support URL | `https://www.snoutbook.in/support` |
| Marketing URL | `https://www.snoutbook.in` |
| Privacy Policy URL (*app-level*) | `https://www.snoutbook.in/privacy` |
| Copyright | `2026 Viraaj Randhawa` |
| Primary / secondary category (*app-level*) | Lifestyle / Social Networking |
| Price | Free, no in-app purchases |
| Availability | India only for 1.0 (see [submission sheet § decisions](app-store-1.0.md#decisions)) |
| Licence agreement | Apple's standard EULA. The site's own Terms still apply; a custom EULA would make Apple's minimum terms, including a postal address, apply to it |
| Content rights | "No, it does not contain, show, or access third-party content" is **wrong**: map tiles come from OpenFreeMap/OpenStreetMap. Answer **Yes**, and that the app has the rights (ODbL attribution is shown on the map) |
| Sign-in required | **No** for browsing; give the demo account anyway (a confirmed email and password account, kept out of this repo) so scanning and adding can be tried ([ADR-0051](../../02-architecture/decisions/ADR-0051-signed-out-read-only.md)) |

`www.snoutbook.in` is the host Vercel serves (the bare domain redirects to it with a 308), so the URLs above are written with `www`. The site is deployed from `build/round5` and was READY on 2026-12-01 at 14:36, with the privacy policy of 25 November 2026.

### App Review notes (App Review Information → Notes)

```
Snoutbook helps people in India recognise and look after community (street)
dogs. People add a dog once with a few photos; anyone who meets the dog later
can scan it to see its page.

SIGN-IN
The app opens without an account: the map, dog pages, comments and the pack
board can be browsed. Scanning, adding a dog and commenting need an account:
use the demo account in Sign-In Information, or Sign in with Apple. Then
confirm you are 18 or over.

TRYING THE MAIN FEATURE
1. Open the Scan tab (the centre button).
2. Use the camera on any dog, or tap the gallery button and pick a clear,
   close photo of a dog.
3. Snoutbook shows up to six dogs that live near where the photo was
   taken, plus "None of these". Pick one and it shows which dog Snoutbook
   guessed. Because the dogs added so far are in India, a reviewer
   elsewhere will usually see "No dogs on file here", "No dogs we can show
   here" or only a few dogs. That is the designed outcome.
4. "None of these" opens Add dog with the photo filled in. "Add dog" also
   works from anywhere.
If the phone has no location, the app asks where the dog was; this can be
skipped.

LOCATION
Optional. Used to show dogs near you on the map, to place a dog's pin, and
to offer nearby dogs after a scan. The distance is worked out on the phone;
the service receives a rough area of about 5 km, which is not stored. To
check the answer, a record of the scan is kept for 24 hours and deleted
within about a day after that. It lists dogs of the area, so it shows
roughly where the scan was made. No user can see it.
A pin is saved to within about 40 m of the spot the user picks for the dog;
the user's exact location is never stored. Declining location
leaves every feature working; the map then opens on a default area.

USER CONTENT
Comments on dog pages can be reported or their author blocked (press and
hold a comment). Reports reach a moderation inbox and are acted on within
24 hours. Words on a blocklist are refused before posting.

ACCOUNT DELETION
The You tab > Delete my account (near the bottom). It works in the app with no
email needed. Accounts made with Sign in with Apple ask the user to confirm
with Apple once more, so the Apple tokens can be revoked.
```

---

## Screenshots

Apple needs **one iPhone set**: 6.9" (1320 × 2868 portrait), 3 to 10 images. The app is iPhone-only (`TARGETED_DEVICE_FAMILY = 1`), so no iPad set. Smaller iPhone sizes are scaled from the 6.9" set.

The eight shots in `assets/screenshots/` are from **August** and show screens that no longer exist (the chat rooms, the old home). Do not upload them.

Shots for 1.0, in order, each a real screen of the release build with real dogs:

| # | Screen | Caption (optional overlay) |
|---|---|---|
| 1 | A dog's page with a good photo, name and the breed card | Every neighbourhood dog, a page of their own |
| 2 | Scan, camera open on a dog | Point, scan, find out who they are |
| 3 | Scan result: the dogs registered nearby, with the one you saw picked | You pick the dog you saw |
| 4 | The map with several community dog pins | Find the dogs near you |
| 5 | The dog walk across a few pins | Plan a walk past them |
| 6 | Add dog, mid-flow | Add a dog in a minute |
| 7 | The pack board | Every dog you meet counts |
| 8 | A dog's DOs and DON'Ts with sources | How to say hello safely |

How they are made: see [submission sheet § screenshots](app-store-1.0.md#screenshots). A simulator run with fake dogs is fine for layout checks but not for the store set, because the dog photos are what sells the app and they must be real.

---

## Google Play graphics

| Store | Required | Size |
|---|---|---|
| Play | Phone, 2 to 8 shots | ≥ 1080 px short edge, at most 2:1 |
| Play | Feature graphic (mandatory) | 1024 × 500 px, in `assets/play/` |
| Play | App icon | 512 × 512 px, in `assets/play/` |
| Apple | App icon | 1024 × 1024 px, no alpha, `assets/app-icon-1024.png`, already in the build's asset catalogue |

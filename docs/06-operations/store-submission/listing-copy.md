# Store Listing Copy — Apple App Store & Google Play

> **Purpose:** Ready-to-paste listing text for both consoles, with every field's character limit checked.
> **Class:** Stable (published artifact) · **Status:** Draft — needs owner review
> **Up:** [Store Submission](README.md) · **Related:** [Product Principles § 5](../../01-product/product-principles.md) · [Known Limitations](../../07-tracking/known-limitations.md)

Everything here is written against [Principle 5 — honest machine, humble claims](../../01-product/product-principles.md). Recognition on real Indian street dogs is **not yet validated** (the `field-v1` bake-off has not run), so no copy below promises that a scan will identify a dog. It says the app *tries*, and shows how sure it is. **Do not "improve" this copy by adding confidence it hasn't earned** — over-claiming here is also the fastest route to a rejection under Apple 2.3 (accurate metadata).

> **Blocked on [Q-002](../../07-tracking/open-questions.md):** "Snoutbook" has not been checked for trademark conflicts or name availability on either store. Do that before pasting any of this in — a rename is cheap now and expensive after screenshots exist.

---

## Google Play

**App name** (≤ 30 chars) — 5 used
```
Snoutbook
```

**Short description** (≤ 80 chars) — 74 used
```
Give a street dog a name that sticks. Register once, recognise them again.
```

**Full description** (≤ 4000 chars) — ~1,830 used
```
Every neighbourhood has them. The brown dog near the tea stall. The one with the notched ear who follows the kids to school. Everyone knows them. Nobody can quite keep track of them.

Snoutbook gives community dogs a lasting identity.

Register a dog once — a few photos, a name, roughly where they hang around — and that dog now exists. The next person who meets them can point their phone at them and find out who they are, who named them, and what's known about them.

WHAT YOU CAN DO

• Register a dog — a short guided flow: photos, a name, an approximate area.
• Scan a dog — take a photo and Snoutbook looks for the closest match among dogs already registered nearby.
• Read a dog's profile — their name, who registered them, roughly where they're usually seen, and a breed estimate.
• Learn how to behave around them — practical DOs and DON'Ts, with the sources cited, so you can tell where the advice came from.
• Talk to your neighbours — Paw Pack rooms for the people looking after the same dogs.

HOW HONEST IT IS

Recognising an individual street dog from a photo is genuinely hard, and we would rather tell you that than pretend otherwise.

• Snoutbook shows you how confident it is. A strong match, a possible match, and "here's the closest dog we found, but we're not sure" are three different screens, and you always know which one you're looking at.
• A scan never claims certainty it doesn't have.
• It only recognises dogs that somebody already registered. An unregistered dog cannot be identified — by us or by anyone.
• It works better on clear, close photos of the dog in daylight, and worse on dark, distant, or cluttered ones.

Treat a match as a strong hint, not proof.

YOUR PRIVACY

• We never store your precise location. Snoutbook records only a rough area — about a 5 km square — so look-alike dogs in different neighbourhoods can be told apart. Location is optional.
• Photos are stripped of EXIF data, including any embedded GPS, on your phone before they are uploaded.
• Dogs are public. People are not. Your email is never shown to anyone.
• No ads. No trackers. No analytics SDKs. We do not sell your data.
• You can delete your account from inside the app.

A NOTE ON SAFETY

The interaction advice in Snoutbook is general guidance, not veterinary or medical advice. Community dogs are animals, not exhibits. Do not approach a dog that is eating, sleeping, injured, or with puppies. If you are bitten or scratched, wash the wound and see a doctor — in India, contact the nearest anti-rabies clinic immediately.
```

**Category:** Lifestyle *(alternative: Social — Lifestyle fits the "know your neighbourhood" framing better)*
**Tags:** pets, community, animals
**Contact email:** `[CONTACT EMAIL]`
**Privacy policy URL:** `[PUBLISHED PRIVACY POLICY URL]` — see [privacy-policy.md](privacy-policy.md)

---

## Apple App Store

**App name** (≤ 30 chars) — 5 used
```
Snoutbook
```

**Subtitle** (≤ 30 chars) — 29 used
```
Know your neighbourhood dogs
```

**Promotional text** (≤ 170 chars, changeable without review) — 148 used
```
Register a street dog once and the whole neighbourhood can recognise them again. Honest about what it knows — and about what it doesn't.
```

**Keywords** (≤ 100 chars, comma-separated, no spaces after commas) — 96 used
```
street dog,stray,community,rescue,animal,pet id,dog scan,neighbourhood,indie,pariah,shelter,feeder
```

**Description** (≤ 4000 chars) — same body as Play's full description above; Apple allows the identical text.

**Support URL:** `[SUPPORT URL]` — a GitHub Pages page or a mailto: landing page is sufficient for review
**Marketing URL:** optional — leave blank for the pilot
**Copyright:** `2026 [ENTITY]`
**Primary category:** Lifestyle · **Secondary:** Social Networking

### App Review notes (paste into "Notes" in App Store Connect)

```
Snoutbook identifies individual community/street dogs from photographs.

DEMO ACCOUNT
Email:    [REVIEW ACCOUNT EMAIL]
Password: [REVIEW ACCOUNT PASSWORD]

The reviewer needs a signed-in account to reach any feature. Please use the
account above rather than creating one.

HOW TO SEE THE MAIN FEATURE
1. Sign in with the account above.
2. Tap "Scan a dog".
3. The app expects a photo of a dog. If the reviewer is not near a dog, please
   use a clear, close-up photo of any dog from the photo library — the picker
   is offered alongside the camera.
4. The app will show one of: a confident match, a possible match, or the
   closest dog it found with an explicit "we are not sure" message. All three
   are correct, designed outcomes.

WHY LOCATION IS REQUESTED
Location is optional and used only to distinguish look-alike dogs in different
neighbourhoods. Only a coarse ~5 km grid cell is ever stored; precise
coordinates are never persisted, and no location history is kept for any user.
Declining location leaves every feature working.

WHY CAMERA AND PHOTO LIBRARY ARE REQUESTED
Photographing a dog is the app's core input, for both registration and scanning.

ACCOUNT DELETION
Settings -> Delete account. It is reachable in-app without contacting support.

The dogs shown in the app are real community dogs registered by users. Dog
profiles are public by design; no personal data of any user is shown beyond a
chosen display name.
```

---

## Screenshots — required sizes

Neither store accepts a submission without screenshots. **None have been produced yet** (see [README § what is blocked](README.md)).

| Store | Required | Size |
|---|---|---|
| Apple | 6.9" iPhone — 3 to 10 shots | 1290 × 2796 px |
| Apple | 6.5" iPhone (only if 6.9" not supplied) | 1242 × 2688 px |
| Apple | 13" iPad — only if the app is offered on iPad | 2064 × 2752 px |
| Play | Phone — 2 to 8 shots | ≥ 1080 px on the short edge, 16:9 or 9:16 |
| Play | Feature graphic — **mandatory** | 1024 × 500 px |
| Play | App icon | 512 × 512 px (32-bit PNG) |
| Apple | App icon | 1024 × 1024 px, no alpha — **generated**, see `assets/app-icon-1024.png` |

Suggested five shots, in order — each should show a real screen, not a mockup:
1. A dog's profile — the "this dog has a name" moment.
2. The scan result card, showing a **confident** match with its similarity score.
3. The scan result card showing a **hedged** result — proof the app admits uncertainty.
4. The registration wizard mid-flow.
5. The DOs & DON'Ts knowledge card with its sources visible.

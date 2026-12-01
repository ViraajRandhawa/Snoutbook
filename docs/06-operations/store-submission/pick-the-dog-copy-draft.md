# Pick the dog: copy drafts (for Vortex)

**Draft. Nothing here is live and nothing here replaces the canonical text yet.** When Vortex approves a section, move it into the file it names and delete it from here: [listing-copy.md](listing-copy.md), the site pages ([site/README.md](site/README.md)), and the iOS string in `app/ios/Runner/Info.plist`. The behaviour is [ADR-0038](../../02-architecture/decisions/) (service branch) and PR #55.

## Needs Vortex

- **Q-006, consent wording.** The note shown before the first pick, and the privacy paragraphs below, say what a pick keeps. Wording is Vortex's to approve.
- **Retention.** The code deletes a pick's crop when its review ends, approved or rejected, or after 30 days without one. With the training opt-in on, an approved crop is kept as training data until it is removed under clause 7.12, the Dog Record is deleted, or the account of the User who made it is deleted (clause 7.11). Confirm that is the intended promise.
- **The 24 h record.** To check a pick, the service keeps a record of each scan for 24 hours and deletes it within about a day after that. It holds the account id, the ids of the dogs of the area and their scores, so it shows roughly where the scan was made (clause 5.3). "Your own location and where you've been are never saved" cannot stay while it exists. The drafts below say so instead. The same sentence is live in [listing-copy.md](listing-copy.md) (YOUR PRIVACY) and, in other words, in Settings and on `site/index.html` ("used once and thrown away"); those need the same decision. Today's record (ADR-0036, up to three dogs) already makes it inexact.

## Listing: full description

Replace the "Scan a dog" bullet:

> • Scan a dog. Take a photo, or pick one from your library, and Snoutbook shows you the dogs that live nearby. You say which one it is. Then see whether Snoutbook guessed the same dog.

Add after it:

> • Play along. Your picks are counted against Snoutbook's own guesses, with a streak for the dogs you both name. Pick "none of these" and you can add the dog.

Replace the first HOW HONEST IT IS bullet:

> • You decide, not the app. Snoutbook never shows how sure it is before you pick, so its guess can't sway you.

Replace "Treat a match as a strong hint, not proof.":

> Snoutbook's guess is a guess. The person who met the dog has the last word.

## App Review notes: TRYING THE MAIN FEATURE

Replace step 3 and 4:

> 3. Snoutbook shows up to six dogs that live near where the photo was taken, plus "None of these". Pick one and it shows which dog Snoutbook guessed. Because the dogs added so far are in India, a reviewer elsewhere will usually see "No dogs on file here" or only a few dogs. That is the designed outcome.
> 4. "None of these" opens Add dog with the photo filled in. "Add dog" also works from anywhere.
> If the phone has no location, the app asks where the dog was; this can be skipped.

Replace in LOCATION, "Used to show dogs near you on the map and to place a dog's pin":

> Used to show dogs near you on the map, to place a dog's pin, and to put nearby dogs first after a scan. The distance is worked out on the phone; the service receives a rough area of about 5 km, which is not stored. To check the answer, a record of the scan is kept for 24 hours and deleted within about a day after that. It lists dogs of the area, so it shows roughly where the scan was made. No user can see it.

## Privacy page (`site/privacy.html`)

Clause text is the policy proposal's (Snoutbook 10, with General for Vortex). The two additions below only cover what its clauses don't say; they use its terms.

Add to clause 5.3, after the proposed text:

> The device also uses its exact position, or the place the User picks, to put nearby dogs in order. That position is used on the device only and is not sent. If the User registers a dog from a scan, the place the User confirms is saved for the Dog Record, as for any other dog.

Add to clause 7.8, after "which position was picked":

> , the dog Snoutbook guessed with its similarity score and the version of the recognition model, whether that dog was among those shown, and the version of the App

Add to the end of clause 7.8:

> If the User answers that none is the dog and then registers it, the new Dog Record's identifier is stored with the answer.

## First-pick note (in the app, flagged Q-006)

> We keep your pick, and this crop of the dog until Snoutbook has checked it. The crop stays to teach Snoutbook only if you turned that on. Bruno's owner never sees who picked. It's never sold or used for ads.

## Training opt-in (in the app, off by default)

On the pick screen:

> This photo may be used to teach Snoutbook to recognise dogs.

In Settings, under "Your data" (policy clauses that quote the switch should use this label):

> Let my picks teach Snoutbook

The existing "Your data" paragraph there says the crop "helps us know them" once a match is confirmed. With the opt-in and the 24 h record that should read (draft until Vortex approves; not changed in the code):

> We never keep your exact location. A scan sends only a rough 5 km area, which isn't stored. To check your pick, a record of the dogs the scan offered is kept for 24 hours and deleted within about a day after that. It shows roughly where you scanned, and no other user sees it. The scan photo isn't kept unless you pick a dog: then the part with the dog is kept until the pick is checked, and stays to teach Snoutbook only if you turn that on below (Privacy Policy, sections 5 and 7).

## iOS location string (Info.plist)

Two sentences of the current string do not hold: a scan "uses only a rough area of about 5 km" (the phone reads its exact fix to order the dogs and sends the rough area), and "Your own location and where you've been are never saved" (the 24 h record above, clause 5.3). Draft:

> Snoutbook shows dogs near you on the map, helps you place a dog's pin, and puts nearby dogs first after a scan. A pin is saved to within about 40 m of the spot you choose for the dog. A scan sends only a rough area of about 5 km. The area isn't stored, but a record of the dogs the scan offered, which shows roughly where you scanned, is kept for 24 hours and deleted within about a day after that.

Same point for [listing-copy.md](listing-copy.md), YOUR PRIVACY, first bullet:

> • Your exact location is never saved. A scan sends only a rough area of about 5 km, which isn't stored. A record of the dogs it offered, which shows roughly where you scanned, is kept for 24 hours and deleted within about a day after that. A dog's pin is saved to within about 40 m of the spot you choose, and pets stay off the map unless their owner turns their pin on.

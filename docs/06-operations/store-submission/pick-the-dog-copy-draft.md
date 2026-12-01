# Pick the dog: copy drafts (for Vortex)

**Draft. Nothing here is live and nothing here replaces the canonical text yet.** When Vortex approves a section, move it into the file it names and delete it from here: [listing-copy.md](listing-copy.md), the site pages ([site/README.md](site/README.md)), and the iOS string in `app/ios/Runner/Info.plist`. The behaviour is [ADR-0038](../../02-architecture/decisions/) (service branch) and PR #55.

## Needs Vortex

- **Q-006, consent wording.** The note shown before the first pick, and the privacy paragraphs below, say what a pick keeps. Wording is Vortex's to approve.
- **Retention.** The code deletes a pick's crop when its review ends, approved or rejected, or after 30 days without one. With the training opt-in on, an approved crop is kept while it helps recognition. Confirm that is the intended promise.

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

> Used to show dogs near you on the map, to place a dog's pin, and to put nearby dogs first after a scan. The distance is worked out on the phone; the service receives only a rough area of about 5 km.

## Privacy page (`site/privacy.html`)

Add to "How location works":

> When you scan, the app uses the exact spot on your phone to put nearby dogs in order. That spot stays on your phone; what we receive is the rough area. If you register a dog from a scan, the place you confirm becomes that dog's pin, like any other.

Add to the photo section:

> When you say which dog a scan shows, we keep your choice, a small crop of the dog, the guess our software made, and how many dogs you were offered, so a Snoutbook reviewer can check the pick. The crop is deleted when the review ends, or after 30 days without one. An approved crop is kept, and used to teach Snoutbook to recognise dogs, only if you turn that on when you pick. It is off unless you do, and you can turn it off again in Settings for later picks. The dog's owner never sees who picked. Choosing "none of these" keeps no picture. We do not sell this and do not use it for ads.


## First-pick note (in the app, flagged Q-006)

> We keep your pick, and this crop of the dog until Snoutbook has checked it. The crop stays to teach Snoutbook only if you turned that on. Bruno's owner never sees who picked. It's never sold or used for ads.

## Training opt-in (in the app, off by default)

On the pick screen:

> This photo may be used to teach Snoutbook to recognise dogs.

In Settings, under "Your data":

> Let my picks teach Snoutbook

The existing "Your data" paragraph there says the crop "helps us know them" once a match is confirmed. With the opt-in that should read (not changed in the code yet):

> The scan photo isn't kept unless you pick a dog: then a crop is kept until the pick is checked, and stays to teach Snoutbook only if you turn that on below.

## iOS location string (Info.plist)

The current string says a scan "uses only a rough area of about 5 km", which is no longer exact (the phone reads its exact fix to order the dogs and sends the rough area). Draft:

> Snoutbook shows dogs near you on the map, helps you place a dog's pin, and puts nearby dogs first after a scan. A pin is saved to within about 40 m of the spot you choose for the dog; a scan sends only a rough area of about 5 km. Your own location and where you've been are never saved.

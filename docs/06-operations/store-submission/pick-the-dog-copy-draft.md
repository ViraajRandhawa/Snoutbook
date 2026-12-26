# Pick the dog: copy drafts (for Vortex)

**Draft. Nothing here is live and nothing here replaces the canonical text yet.** When Vortex approves a section, move it into the file it names and delete it from here: [listing-copy.md](listing-copy.md), the site pages ([site/README.md](site/README.md)), and the iOS string in `app/ios/Runner/Info.plist`. The behaviour is [ADR-0038](../../02-architecture/decisions/) (service branch) and PR #55.

## Ruled on 2026-12-01 (Vortex)

- **Policy wording** (clauses 5.3 and 7.7 to 7.12): approved for now and ships with the build. It is in `site/privacy.html` on PR #56 and nowhere here.
- **Retention**: a pick's crop goes when its review ends, or after 30 days without one, and is kept only if teaching was on for that pick.
- **An older build's plain "yes" does not teach Snoutbook.** No text in the app may say it does.
- **Teaching is on by default, with an opt-out** on the pick screen, in the first-pick note and in Settings (afternoon ruling, replaces "off by default"). The other texts here are approved; the lines marked *new* below are the reworded ones he has yet to see.

## Still needs Vortex

- **The lines marked *new***: the first-pick note, the end of the Settings paragraph, the second line of the notice and the pick screen's label. All are in the code.
- **"No dogs we can show here"**, the page for an empty scan when the service named dogs the app can't offer: "Some dogs may be registered around here that we can’t show. Scan again, or register this dog if you’re sure they’re new."

Moved into their files on 2026-12-02 and deleted from here: the iOS location string (`app/ios/Runner/Info.plist`), the listing and App Review notes ([listing-copy.md](listing-copy.md), with its YOUR PRIVACY bullet rewritten to match the iOS string), and `site/index.html` step 2 and its Location line.

## First-pick note (in the app, Q-006, *new*, with the switch under it)

> We keep your pick, and this crop of the dog until Snoutbook has checked it. A checked photo then stays to teach Snoutbook to recognise dogs, unless you turn that off here. You can turn it off later in Settings too, for the picks you make after that. Bruno's owner never sees who picked. It's never sold or used for ads.

## Teaching choice (in the app, on by default)

One label on the pick screen, in the first-pick note and in Settings (clauses that quote the switch use it; *new* on the pick screen, which said "This photo may be used to teach Snoutbook to recognise dogs."):

> Let my picks teach Snoutbook

Under the switch, *new*:

> On for this account on this phone: photos you pick a dog for from now on may be used
> Off for this account on this phone: photos you pick a dog for from now on are not used

The existing "Your data" paragraph there says the crop "helps us know them" once a match is confirmed. It now reads (*new* at its end; the part about the map stays as it was):

> We never keep your exact location. A scan sends only a rough 5 km area, which isn't stored. To check your pick, a record of the dogs the scan offered is kept for 24 hours and deleted within about a day after that. It shows roughly where you scanned, and no other user sees it. The scan photo isn't kept unless you pick a dog: then the part with the dog is kept until the pick is checked, and a checked photo stays to teach Snoutbook unless you turn that off below, for this account on this phone (Privacy Policy, sections 5 and 7).

## Notice that the policy changed (in the app, clause 19.1)

Shown once per account and phone, above the bottom menu, to anyone who didn't accept the new policy in this build. Off until `kPolicyDate` (`app/lib/features/shell/application/policy_notice.dart`) is set to the policy's "Last updated" date on release day; a dispatched build without it fails. The card shows the title, one line and the buttons; tapping it opens the lines in full. The text below is the one of 2 December 2026. The app's text of 26 December, approved by the owner, is in `app/lib/features/shell/presentation/policy_notice_card.dart`.

> **Our Privacy Policy has changed**
> What we keep when you pick a dog, and for how long.
> *(after a tap)*
> When you pick a dog after a scan, the part of the photo with the dog is kept until the pick is checked, for up to 30 days. A record of the scan is kept for 24 hours and deleted within about a day after that.
> A checked photo is kept to teach Snoutbook to recognise dogs, unless you turn that off. The switch is in Settings and on the pick screen. *(new)*
> [Read the Privacy Policy] [OK]

## Delete account screen (in the app, *new*)

What gets deleted:

> Your sign-in. You won’t be able to sign in to this account again.
> Your display name, block list and 18+ confirmation.
> Your map pins.
> Your comments. The dog’s page shows “Comment deleted.”
> Your pack board score, and the list of dogs you met and added.
> Your answers about scans, and the pictures kept with them.
> If you used Sign in with Apple, we also ask Apple to cut the link. If that fails, remove Snoutbook in your Apple Account settings.

What stays:

> The dogs you registered stay with their photos, so people can still find them. Your name comes off and they’ll show “Registered by a neighbor”.
> After that, nobody can edit them. If you don’t want a dog to stay, archive or delete it first.
> Records of your last scans. Each is kept for 24 hours after its scan and deleted within about a day after that.
> An open report that involves you, until it’s settled.

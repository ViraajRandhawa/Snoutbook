# Full Test Pass (owner, on real phones)

> **Purpose:** Every check to run by hand on the current builds, and how to write each bug down so another AI agent can fix it.
> **Class:** Living · **Status:** Active (written 2026-12-19 for TestFlight 4631 and the first Android build)
> **Up:** [Index](../INDEX.md) · **Related:** [Bug registry](../07-tracking/bugs.md) · [Known limitations](../07-tracking/known-limitations.md) · [AGENTS.md](../../AGENTS.md)

## Before you start

- **Builds:** iPhone = TestFlight 4631 (or newer). Android = the Play internal-test build once it is up. Write the build number on every bug.
- **Accounts:** your main account and one throwaway account. Never use the Play reviewer demo account for testing: if its password or data changes, the store review fails.
- **Second phone:** a few tests need two phones (marked 👥). Borrow one or skip those.
- **Networks:** good Wi-Fi, mobile data, airplane mode, and a weak signal (a lift, a basement, or a far room).
- **Record:** turn on screen recording before anything flaky. A 10-second clip is worth more than a paragraph.
- **Not bugs** (don't report): Android has no push notifications in this build. A dog nobody added can't be recognised. Recognition is still unproven on real street dogs, so a wrong guess alone isn't a bug, but a crash, a hang, a wrong screen or a wrong message is. More in [Known limitations](../07-tracking/known-limitations.md).

## How to report a bug

One block per bug. Paste them all into the agent at the end, or note them as you go.

```
[TEST ID] short title
Phone + OS + build: iPhone 15, iOS 26.2, TF 4631
Account: main / throwaway / signed out
Network: Wi-Fi / data / airplane / weak
Steps: 1. … 2. … 3. …
Expected: …
Actual: … (exact words of any message)
Every time? yes / 2 of 5 / once
Severity: S1 core loop broken · S2 feature broken · S3 annoying · S4 cosmetic
Clip/screenshot: yes/no
```

Tick `[x]` as you go. Anything strange that is not on the list: report it under the closest section with the ID `X-<section>`.

## A. Install and first launch

- [ ] **A1** Delete the app, install, open. The 3-page intro shows. Skip works; Get started works. Neither shows again after a restart.
- [ ] **A2** Signed out, the map opens. You can browse dogs, open a dog page and read it without an account.
- [ ] **A3** Signed out, try Add dog, Scan, comment, My dogs: each asks you to sign in or create an account, with no crash or blank screen.
- [ ] **A4** First launch in airplane mode: the app opens and says it is offline. Turn the network on: it recovers without a restart.
- [ ] **A5** Permission prompts (location, camera, photos, notifications) appear only when needed, and the words match what happens next.

## B. Accounts and sign-in

- [ ] **B1** Create an account with email and password. The confirmation email arrives, is branded, and its link works.
- [ ] **B2** Wrong password, unknown email, weak password, no network: each gives a clear message, never "something went wrong".
- [ ] **B3** Sign in with Apple (iPhone): a new account gets its name and email. Cancel halfway: you are back where you were.
- [ ] **B4** Sign in with Google, then sign out and sign in with Google again. Both work. (Android: the most important check there.)
- [ ] **B5** The 18+ question appears once per account. Saying no doesn't let you in. On a second phone with the same account, it isn't asked again.
- [ ] **B6** Pick a username: taken, too short, bad characters, offline, and a reserved one ("admin") each give the right message. A good one saves.
- [ ] **B7** An existing account without a username is asked once. "Not now" works and isn't repeated every launch.
- [ ] **B8** Display name: "Snoutbook Team", "b1tch" and "f u c k" are refused. "K Y Singh" and a Hindi name save.
- [ ] **B9** Kill the app and reopen: still signed in. Sign out, kill, reopen: signed out.
- [ ] **B10** Forgot password (if offered): the email arrives and resetting works.
- [ ] **B11** 👥 Change your password on phone 1: phone 2 signs out cleanly, not half signed in.

## C. Add a dog (the core loop: test hardest)

- [ ] **C1** ⚠️ Known bug: the camera in Add dog goes blank. Record exactly: from which screen you opened Add dog, whether Scan was open before, iPhone or Android, whether the album's small live tile or the full camera is blank, and whether waiting, leaving or reopening fixes it.
- [ ] **C2** Open Add dog fresh after an app restart, without visiting Scan first: is the camera live?
- [ ] **C3** Open Scan, then go to Add dog: is the camera live? And the reverse: Add dog, then Scan.
- [ ] **C4** Camera permission off in phone Settings: Add dog says the camera is off and offers Settings. Turn it on, come back: the camera works without a restart.
- [ ] **C5** Take photos with the full camera: shutter, flash, zoom pills, switching lenses. Each photo lands in the album.
- [ ] **C6** Tap the shutter twice fast: you get one or two clean photos, no freeze.
- [ ] **C7** Add photos from the camera roll: rotation and framing are kept, and location data is not shown anywhere.
- [ ] **C8** With one photo, the dimmed Next says a second photo is needed. With 2+, Next opens Details once (tap it fast twice).
- [ ] **C9** The same photo added twice goes in once and says so. At the photo limit, adding more says so.
- [ ] **C10** Details: name with Hindi letters and emoji up to the counter. Notes up to the counter. A place name over 60 letters.
- [ ] **C11** Place and pin: search a place, move the pin, use "my location". Location off: it still lets you place a pin.
- [ ] **C12** Breed guess shows and can be changed.
- [ ] **C13** Tap Add: the progress bar never jumps back and the celebration shows. The dog appears in My dogs and on the map.
- [ ] **C14** Tap Add and leave the screen at once: the dog is still added.
- [ ] **C15** Weak signal or airplane mode during Add: within about 2 minutes it either finishes or says to try again, your photos are kept, and tapping Add again works.
- [ ] **C16** Go back from Details to the album: your photos are still there. Cancel after typing a name asks "Discard this dog?".
- [ ] **C17** Background the app mid-add for a minute, come back: nothing lost, nothing added twice.
- [ ] **C18** Add 3 dogs in a row: the second and third start with an empty album, not the last dog's photos.

## D. Scan

- [ ] **D1** Scan opens with a live camera. Shutter, flash and zoom work.
- [ ] **D2** Scan a dog you added: nearby dogs are offered; pick yours; see whether Snoutbook guessed the same dog; points and streak update.
- [ ] **D3** Scan from the camera roll.
- [ ] **D4** Scan a photo with no dog (a wall, a cat): it says no dog. Try again re-scans the same photo.
- [ ] **D5** "None of these" leads to adding the dog, with the photo carried over.
- [ ] **D6** Scan, then scan again before answering the first: answering the first still counts.
- [ ] **D7** Airplane mode just as you confirm a pick, then back online: the pick is saved once, not lost and not doubled.
- [ ] **D8** iPhone with Precise Location off: you're asked for precise location at scan time, once per run.
- [ ] **D9** Daily points limit: after it, the app says "No more points today", not an error.

## E. Dog page and editing

- [ ] **E1** Photos show as framed, swipe well, and open full screen.
- [ ] **E2** Name, @username of who added it, breed guess, DOs and DON'Ts with sources. Every link opens.
- [ ] **E3** Edit name, notes, place: Save works, errors show inside the sheet, and the page updates without reopening.
- [ ] **E4** Add a photo in Edit (camera and roll), remove one, change the key photo. A held photo shows IN REVIEW.
- [ ] **E5** Turn the map pin off and on: the switch and the map agree.
- [ ] **E6** Archive, restore, delete: each finishes even if you leave the page mid-way. The map and My dogs update at once.
- [ ] **E7** Someone else's dog: no edit or delete controls.

## F. Comments (notes on a dog's page)

- [ ] **F1** Post, see it at once, delete your own. The length counter matches the limit.
- [ ] **F2** A swear word is blocked with a clear message.
- [ ] **F3** 👥 Comment on phone 2: it shows on phone 1 without leaving the page. Delete it on phone 2: it leaves phone 1.
- [ ] **F4** Background the app 5 minutes while someone comments: it's there on return.

## G. Map, Near you, walk

- [ ] **G1** The map opens with location off (over India), and with location on (around you). Pins, counts and clusters are right.
- [ ] **G2** Tap a pin: the right dog opens. Back returns to the same map spot.
- [ ] **G3** Near you lists nearby dogs with sensible distances. Plan a walk: the route and stops make sense.
- [ ] **G4** A pet with its pin off is not on the map.

## H. My dogs, pack board, You

- [ ] **H1** My dogs lists every dog you added (more than a few if you have them). Delete from a row's menu: it leaves at once, with no error after "was deleted".
- [ ] **H2** Pack board: your chosen name, never an email. Your points match what you earned. (It restarts on Monday.)
- [ ] **H3** You: avatar from camera and roll, change name, change username (then blocked for 7 days, with the date said).
- [ ] **H4** Every Settings row opens and comes back: About pages, privacy, terms, help and contact links.

## I. Notifications (iPhone only)

- [ ] **I1** New account: the map or My dogs asks "Hear about dogs near you?". Turn on → allow.
- [ ] **I2** Notifications denied in phone Settings: the switch snaps back and offers Settings.
- [ ] **I3** Tap a notification while the app is closed and while signing in: it opens the right dog once you're in.

## J. Delete account

- [ ] **J1** On the throwaway account: open Delete account, back out, open again: a fresh screen. Delete: you're signed out, and its dogs and comments go.
- [ ] **J2** Apple account: iOS asks for one more Apple confirm. Afterwards Snoutbook is gone from Apple ID → Sign in with Apple (may need the server key: report what you see).
- [ ] **J3** Sign up again with the same email: it works as a new account.

## K. Everywhere (spot-check on each main screen)

- [ ] **K1** Airplane mode on each screen: a clear offline message, no endless spinner, recovery when back online.
- [ ] **K2** Kill the app mid-action (adding, editing, posting): reopening is clean.
- [ ] **K3** Dark mode, and the largest text size: nothing cut off or overlapping.
- [ ] **K4** A small phone or split screen, if you have one: buttons reachable, nothing hidden behind the keyboard.
- [ ] **K5** Android: the back gesture on every screen goes where you'd expect and never exits mid-flow without asking.
- [ ] **K6** Typos, wrong words, or anything that sounds robotic: note the screen and the exact text.

## L. Website and emails

- [ ] **L1** www.snoutbook.in on a phone: every page loads; links, privacy, terms and support work.
- [ ] **L2** /android: join the waitlist with a spare email. The confirmation email arrives, branded. Leaving the list works.
- [ ] **L3** Welcome email after a new sign-up: branded, links work.

## When you're done

Paste every bug block into the agent with: "File these in docs/07-tracking/bugs.md as new BUG rows, then fix them one PR per bug, following AGENTS.md." Keep C1 first.

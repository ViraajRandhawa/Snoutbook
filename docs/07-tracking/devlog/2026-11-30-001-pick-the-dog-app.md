# Devlog 2026-11-30-001: Pick the dog, the app side

> **Purpose:** Records development session 001 of 2026-11-30 (app).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0036](../../02-architecture/decisions/ADR-0036-scan-confirmations.md), [copy drafts](../../06-operations/store-submission/pick-the-dog-copy-draft.md)

| Field | Value |
|---|---|
| **Date** | 2026-11-30 |
| **Session objective** | Round 6, app: a scan offers the dogs nearby, the scanner picks one, the pick is kept for training and is a small game against Snoutbook's own guess |
| **Confidence level** | Medium. Everything is tested in CI only (no Flutter on this machine), against fakes; no scan has been made against a service with `pick=1` |

## Tasks completed

- Ranking on the phone by distance, up to six dogs, an AI-only outside dog in one slot at most and only at band high. The exact spot never leaves the phone; the service still gets a geohash-5 cell.
- The pick screen: no score or "best match" before the pick, "None of these", then the reveal, tally and streak. No meet until the pick is saved, and only for camera scans.
- "None" starts Add dog with the photo and place; registering it links the scan to the new dog.
- A page to say where the dog was, when neither the phone nor the photo says.
- An answer without `modelId` (a service without picks) keeps the old result screens.
- Training opt-in on the pick screen and in Settings: off by default (on since 2026-12-01, below), remembered per account only once turned on, stored as `trainingOk: true` on a `yes` pick and otherwise absent.
- Reviewing a pick deletes its crop unless the opt-in was on (ADR-0039, service branch); "Learned photos" leaves out picks that may not teach.
- The emulator tour passed for the first time (run 46375740291): the runner has 2 vCPUs, so the emulator now gets 2 cores and 2 GB, with the Gradle daemons stopped and the prebuilt APK driven. Its pick shots ran signed out, without the app's paper; the harness now fakes the profile write and paints it.
- An unsure breed guess reads "Looks mixed, or hard to tell" instead of "Looks mostly Mixed / unsure".
- PR #51 merged in (emulator tour, lost camera photo), and the tour now walks the pick screens.
- Copy drafts for the listing, App Review notes, privacy page, iOS location string and first-pick note. None of it is live; the first-pick note ships in the code and waits on Q-006.

## Decisions

- `confirmQuota` used up: the person still sees the reveal, but the pick is not saved and earns no points.
- A "none" that can't be written never holds up adding the dog; it is then not linked.
- "None" never counts toward the tally or breaks a streak, so nobody is nudged into naming a wrong dog.
- The tour runs on pull requests that touch `features/scan/presentation`.

## Still open

- Q-006 wording and the retention promise (Vortex).
- The "Your data" paragraph in Settings and the privacy page (§ 5.3, § 5.4) need Vortex's wording before this build ships.
- `ADR-0038` and the rules are on the service branch; the two must merge together.

## Review fixes (2026-12-01)

From Snoutbook 10's review of PR #55 and the findings of the #56 review that were the app's:

- A pins read that fails, or an answer without `areaScores`, is told apart from an empty area: the scan's candidates are offered, and with none the page says the dogs here couldn't be checked. An empty `areaScores` list still means nobody lives around (API contract).
- The dogs are chosen by value and shown in an order drawn from the scan's and the dogs' ids, so neither a tie at 0 m nor the slot of the dog from elsewhere tells the guess. The area line on the cards went for the same reason.
- A pick whose reply was lost: on a refusal the stored answer is read. The same pick goes on to the meet; another one is named.
- Which dogs are read by id no longer depends on the exact place. The service's rows are read first and repeated exactly as the receipt has them.
- One pick per double tap; the first-pick note and the Add dog prefill belong to an account; a dog that is gone is said to be gone and drops out; a slow meet never holds up a saved pick; a fix vaguer than 100 m sets no pin.
- Dogs with no `registeredBy` are never offered (the rules refuse a pick of one).
- In-app text no longer says a plain "yes" teaches Snoutbook (the result after a yes, the first confirmation note, Learned photos). The Settings paragraph waits for Vortex.
- Account deletion also deletes `pendingMeets/{uid}`; until the rules of PR #56 are live, a refusal there is passed over.
- The tour's `adb` calls no longer eat the log they are fed from, and a picture asked for and missing fails the tour.

`metDogsProvider` reads the newest 300 meets; the `meets` (`uid`, `at`) index it needs is on PR #56 and deploys before this build.

## Notice of a changed policy (2026-12-01)

Clause 19.1 promises that material changes are notified in the app and nothing did. A small card above the bottom menu (title and one line; a tap opens the rest) now tells each signed-in account once per phone (`policySeen.<uid>` older than `kPolicyDate`); accepting at the age gate counts as told. `kPolicyDate` is a placeholder until release day: with it the card is off, and `policy_date_test.dart` refuses a dispatched iOS or Android build. The text is a draft and Vortex may drop the whole commit. The answer is kept on the phone only, so someone who accepted in this build is told once more after reinstalling.

## Tour timing and dark My dogs (2026-12-01)

The tour's `12-dark-my-dogs` showed nearly black menu dots and status icons. Not the app: four runs caught four moments of the switch from light to dark (still light, dots dark, dots white with dark status icons), because the runner can be seconds behind the app, and the app only waited a fixed time. Now the runner answers each request (a file in the app's cache) and the app waits for the answer, then for the page or the theme to have changed; Back not closing the dog page fails the tour. A widget test switches the theme while a page is open and checks the dots and the status icons.

## Dogs that can't be offered (2026-12-01)

Snoutbook 10's re-read of `3ec23e2`: a round can be complete and still empty while the service named dogs (an area dog whose pin ran out after 28 days, an outside candidate below the high band). It then said "No dogs on file here". Those dogs are still not offered (round 6, point 2), but `PickRound.nobodyHere` is true only when the service named nobody, and otherwise the page says "No dogs we can show here", with Register.

## Teaching is on by default (2026-12-01)

Vortex's ruling replaces "off by default": the checkbox and the Settings switch start on, with an opt-out. The stored choice is now an explicit true or false, per account on this phone; a choice that isn't loaded or can't be read counts as off, so a pick then carries no `trainingOk`. "On" counts only once it is stored, "off" at once. The first-pick note says it and holds the switch, and its key is new, so nobody who saw the older note goes past this one. The ADR that replaces ADR-0039's default belongs to the service branch.

The choice is not kept on the server: `users/{uid}` is readable by everyone signed in, and its rules take no other field. A new phone or a reinstall starts on again, with the note before the first pick.

The emulator tour on 7c86aed stopped after `16-dark-dog-profile`: the map behind another tab redraws its layers after the light/dark switch, and the tour closed it midway (`MAP_NOT_READY`, uncaught, from `_onStyleLoaded`). That code is older than this branch. The error is now dropped when the page is already gone, and still thrown when it isn't. The tour on 55f90e1 had failed differently: the driver never reached the app, so it took no pictures.

## A closed map, and the note after a restore (2026-12-01)

The combined tour died on `MissingPluginException(map#getVisibleRegion)`: the fix above only knew `PlatformException`. Every call to a map now goes through `runMapCalls` (`map_calls.dart`), in the dog map and the location picker: both failures are dropped once the map on screen is another one or gone, and thrown while it is open; after each wait the map is checked again before the next call. The plugin adds its own annotation layers when a style loads, in calls nobody guards; the app uses none of them, so both maps now ask for none. `map_closed_test.dart` runs the real plugin up to its method channel and was pushed alone first, to see it fail without the fix.

The teaching choice stays per phone for 1.0. A restored backup must not skip the note that explains it: "note seen" now also needs an empty file in the app's cache folder (`pick_note_seen.dart`, `path_provider`), which Android's Auto Backup and device transfer and iOS's backups leave out. The choice itself may come back with a restore (`shared_preferences` is backed up as before, on both); the note then shows it as restored. When the phone empties the cache, the note is shown once more. Excluding the preferences file from Android's backup was not done: it also holds the age gate and the policy notice, and iOS has no such exclusion. Tested: the file and preference logic, and the pick flow with the mark gone. Not tested: a real backup and restore on a phone.

Settings says the switch is "for this account on this phone".

## The delete screen says what is deleted (2026-12-02)

The in-app delete screen listed a "scan history" no build of the app writes, and left out map pins, the pack board record, scan answers with their pictures, the 18+ confirmation and the Apple link. It now lists what the erase code removes, and what stays: registered dogs, the last scans' 24 h records, an open report. The step texts follow. The `scans` step itself is kept, in case such documents exist. The profile page and the comments now say "a neighbor", like the policy, the pack board and the stored attribution. Tests: the list, no scan history anywhere, and the screen and each step at 320 px with text at 200%.

The rules fixture test (`5a39d89`, branch `test/pick-contract`) needs `tools/fixtures/app_writes.json`, which only PR #56 has. It goes on the round branch once both are in.

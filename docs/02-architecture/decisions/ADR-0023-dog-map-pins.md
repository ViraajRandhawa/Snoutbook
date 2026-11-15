# ADR-0023: The dog map reads a separate pin collection, street dogs at ~150 m, pets at ~1 km and only by opt-in

> **Purpose:** Records how the dog map stores and shows where dogs are: what a map pin holds, how coarse it is for street dogs and for pets, how long it lasts, and how the rules keep it that way.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Data Model § mapPins](../data-model.md#mappinsdogid) · [Security § privacy commitments](../security.md) · [ADR-0008](ADR-0008-soft-candidate-filtering.md) (the geohash-5 area this does not change) · [ADR-0012](ADR-0012-public-read-dog-profiles.md) · [ADR-0004](ADR-0004-firebase-backend.md) (no Cloud Functions)

## Decision

The app gets a **map** of dogs near you, as a new item in the bottom menu. Owner's brief (2026-11-16): "kinda like pokemon go but with dogs", with a choice to share a dog's location and a plain warning for pet owners.

1. **Tiles and style.** MapLibre with OpenFreeMap vector tiles: no API key, no billing. The style JSON is bundled with the app and painted in the notebook tokens, light and dark. Country and state boundary layers are removed from the style, so the app never draws a disputed border. Attribution "© OpenStreetMap contributors · OpenFreeMap" is always visible.
2. **Pins live in their own collection, `mapPins/{dogId}`**, holding only what the map shows: the cell, the kind, the name, a small thumbnail, when the pin was placed and, for street dogs, when it expires. Nothing else from the dog is copied, and no user id is stored on a pin. Field list in the [data model](../data-model.md#mappinsdogid).
3. **The cell is the position.** A street dog's pin is a **geohash-7 cell** (about 150 × 150 m); a pet's is a **geohash-6 cell** (about 1.2 × 0.6 km). The pin is drawn at the cell's centre, never at the spot. Exact coordinates are reduced to the cell on the phone and never leave it. `firestore.rules` rejects any other cell length for the kind.
4. **A dog has a kind.** `dogs.kind` is `street` or `pet`, asked at registration and editable. Dogs registered before this have no kind and no pin until their registrant picks one.
5. **"Show on map" defaults differ by kind.** A new street dog: on, because a street dog's map pin is the point of the map. A pet: **off**. Turning it on for a pet first shows a sheet saying plainly that a pet's location is usually its home and that the pin will show the area around it. Turning it off deletes the pin at once. The toggle shows whether a pin exists; there is no separate stored flag.
6. **Street-dog pins fade and then go after 28 days.** The pin is full strength for a week, then fades; 28 days after it was last placed, `expireAt` passes, the app stops showing it and a Firestore TTL policy deletes it. The registrant puts it back by tapping "Seen here today" on the dog's profile, which places it at their current cell. **Pets don't expire**: a pet pin is the area the owner chose to show and stays until they turn it off.
7. **Your own location is a dot on your phone only.** MapLibre draws it from the device's location; it is never stored, sent or logged. Location permission is asked when the map is first opened, not at launch.
8. **Only the dog's registrant writes its pin.** Anyone signed in can read pins, in queries of at most 200. Pins are queried by geohash prefix for the visible area.
9. **The pin and the dog cannot disagree.** The rules check each against the other in the same write: a pin's kind and name must equal the dog's, the dog must be active, and a dog cannot be archived, change kind or name, or lose its registrant while a pin for it would be left behind or out of step.

The dog's `approxLocation` (geohash-5, [ADR-0008](ADR-0008-soft-candidate-filtering.md)) is unchanged: it stays the matching signal, and the pin is a separate thing the person chooses to show.

## Context

- **The owner wants a map**, reachable from the bottom menu, showing dogs around you. That needs a position finer than the ~4.9 km geohash-5 the app stores today: at 5 km every dog in a neighbourhood sits on one point.
- **Until now the app promised "no fine location for any dog"** ([Security](../security.md) privacy commitment 3). A map of street dogs at street level is a deliberate change to that promise, so it needs its own record and its own enforcement.
- **Street dogs and pets are different privacy cases.** A community dog lives on a public street and the people around it already know where it is; showing that street is the point. A pet lives in someone's home, so a pet's pin is a pin on a person's address. Under the ABC Rules 2023 a sterilised dog goes back to the place it was caught and residents' associations set its feeding spots, so a street dog's area is already community knowledge.
- **No Cloud Functions** ([ADR-0004](ADR-0004-firebase-backend.md)), so nothing server-side can derive a coarse pin from a fine one. The coarsening has to happen on the phone and the rules have to make anything finer impossible to store.
- **`dogs/{dogId}` is public read** ([ADR-0012](ADR-0012-public-read-dog-profiles.md)) and holds much more than the map needs, including a ~200 KB hero photo.

## Alternatives considered

### Option A — A separate `mapPins` collection holding only what the map shows (chosen)

- **Pros:** The rules can enforce the cell length per kind on a small document and nothing else leaks. A map query downloads names and 96 px thumbnails, not hero photos. Read access can be tighter than the dog's (signed in, capped queries). Deleting a pin is deleting one document. A pet that isn't shown has no document at all, so there is nothing to leak.
- **Cons:** Name and kind are copied, so the pin and dog can drift. The rules close that (Decision 9), at the cost of a few `getAfter`/`existsAfter` calls per write.

### Option B — Put a fine cell on the dog document (rejected)

- **Pros:** No second collection.
- **Cons:** Dogs are public read without sign-in, and a pet's hidden cell would still sit in a public document; "hidden" would mean "not drawn". A map query would download every dog's hero photo. Prefix queries would run over all dogs including archived ones.

### Option C — Show dogs at their geohash-5 area (rejected)

- **Pros:** No change to the location promise.
- **Cons:** Every dog in a 5 km area sits on the same point. That is a list, not a map, and not what the owner asked for.

### Option D — Let anyone who scans a dog refresh its pin (rejected for now)

- **Pros:** Pins would stay fresh without the registrant, which is closer to the owner's "pokemon go" idea.
- **Cons:** Anyone could move any dog, and each refresh would publish where a scanner stood at a known time. It needs abuse limits the rules can't express without Cloud Functions. It goes to the owner as a later proposal, not into V1.

## Why 150 m, 1 km and 28 days

- **150 m (geohash-7) for street dogs** is about one or two blocks: enough to find the dog's street, not enough to stand a person on a doorstep. Finer (geohash-8, ~38 m) would put pins on single buildings. Coarser (geohash-6) puts a neighbourhood's dogs on one point again.
- **~1.2 × 0.6 km (geohash-6) for pets** is the owner's "~1 km": it says which part of a neighbourhood, across hundreds of homes, which is what a pet owner reasonably shares. Geohash cells are rectangles; the long side runs east–west.
- **28 days for street-dog sightings.** A community dog keeps the same few streets for years, so a pin a few weeks old is usually still right; a week away for an ABC (sterilisation) drive should not remove it, so the first week shows at full strength. But dogs die, get adopted or are moved, and a pin nobody has confirmed for a month is a claim nobody is keeping. Four weeks also bounds how long a placed pin says anything about where its registrant stood. If pilot maps empty out because registrants don't tap "Seen here today", the fix is Option D (with its own ADR), not a longer N.

## Trade-offs accepted

- **A pin says roughly where its registrant stood when they placed it.** The pin stores no user id, but Firestore shows every reader a document's update time, and the dog names its registrant. So a careful reader can learn "this person was within ~150 m of here at that time". Accepted: it is a public street, it is in the past, the person chose to place it, and the register screen says the pin goes where you are standing. Pets are the case where this matters, and they are off by default with a warning.
- **Expired pins linger up to a day or so.** Firestore TTL deletes documents some time after `expireAt` passes, not at the moment. The app hides pins past `expireAt` itself, so a user never sees one; a raw reader might, briefly.
- **Approximate location on iOS can't make a street pin.** With Precise Location off, iOS gives a fix several kilometres wide, so a geohash-7 cell from it would be a wrong pin. The app checks the fix's accuracy: worse than ~100 m for a street dog (~600 m for a pet) and it doesn't place the pin; it says why.
- **A pet pin with an owner who stops using the app stays up** until they turn it off or delete their account. That is their choice and is stated on the warning sheet.
- **Copies of name and thumbnail.** The thumbnail is refreshed when the registrant edits the dog or places the pin, so a retaken hero photo can show an old thumbnail on the map until then.

## Consequences & long-term implications

- **Account deletion deletes the person's pins before de-attributing their dogs.** After de-attribution nobody can satisfy the registrant check, so a pin left behind could never be removed by a user. The rules refuse a de-attribution while the dog's pin still exists, and the pin delete and the de-attribution go in the same batch. Each pair costs two rules lookups, so these batches hold at most 5 dogs (Firestore allows 20 lookups per batch).
- **The maintainer must delete the pin when archiving a dog through the Admin SDK.** Admin writes skip the rules, so Decision 9 doesn't run for them. Street pins expire anyway; a pet pin would not.
- **The location promise changes.** [Security](../security.md) commitment 3 now reads: no location history for any person; dogs have a ~5 km area, plus a ~150 m street-dog pin or an opted-in ~1 km pet pin on the map. The privacy policy and the iOS location string change to match (`NSLocationWhenInUseUsageDescription` no longer promises only a 5 km area).
- **Every viewed map area is requested from OpenFreeMap**, with the phone's IP address, as with any map. That goes in the privacy policy. We store none of it.
- **New deploy:** rules, the `mapPins.expireAt` TTL field override, and an app build, together.

## Reversibility

**Reversible.** Removing the map is deleting the `mapPins` collection, its rules and the menu item; `dogs.kind` is harmless to leave. A pin that was shown must be assumed seen, so reversal protects only the future.

**Revisit triggers:** (a) any report of a person being found or harassed through a pin: pets come off the map and street pins go coarser; (b) pilot maps empty out because pins expire: consider Option D with its own ADR; (c) a store or legal review objects to street-level pins: move street dogs to geohash-6.

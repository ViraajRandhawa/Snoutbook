# ADR-0047: A dog's place says where it came from and how far to trust it

> **Purpose:** Records how the Add Dog form decides where a dog lives, and what it stores about that decision.
> **Class:** Permanent · **Status:** Accepted · **Supersedes:** nothing (adds to `homeSource`, see [Data Model](../data-model.md))
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0033](ADR-0033-centred-pin-area.md) (the pin) · [ADR-0048](ADR-0048-100m-circle.md) (the circle) · [Data Model § dogs](../data-model.md) · [Security](../security.md)

## Context

Round 8, R9 to R11. Vortex added Tim from gallery photos taken on Havelock Island while he was at home in Delhi. The form used the phone's position at upload, so Tim's pin landed in Delhi with nothing to say it was a guess. The form had a single `homeSource` (`area`, `pin`, `here`, `checked`). It could not say that a place came from a photo's GPS. It also could not say that two clues disagreed, or how much anyone should trust the result.

## Decision

1. **Six sources, each with a fixed confidence and a chip** (`PlaceSource`, `app/lib/core/location/place_trust.dart`):

   | source | when | chip | confidence |
   |---|---|---|---|
   | `here` | photos taken in Snoutbook's camera, and the phone had a fix within 100 m, at most 2 min from the shot | HERE NOW | high |
   | `photo` | gallery photos carry GPS, all within 1 km of each other | FROM PHOTO | high |
   | `pinned` | the person moved the pin, or answered which place is right | PINNED | high |
   | `typed` | only a typed area or street, looked up on the phone | TYPED | medium |
   | `upload` | only the phone's position when the photos were added (no GPS in them, or a fix too rough or too old) | CHECK | low |
   | `conflict` | two clues more than 5 km apart, and nobody has said which is right | CHECK | low |

2. **The phone judges; the person settles a conflict with one tap.** `judgePlace` weighs camera shots, gallery GPS and the phone's fix when the form opens. Photos more than 1 km apart, or photos and phone more than 5 km apart, make a conflict. The form then shows one inline question under the place row, never a dialog: "Photo taken in {place}. Does {name} live there?", with both place names as the answers. The answer becomes `pinned`. A place a scan handed over (the "none of these" path) is held and is not re-judged.

3. **Stored on the dog document:** `placeSource` and `placeConfidence` are always written together. The rules check that the confidence matches the source. When a clue lost a conflict, `placeEvidence` {`source`, `geohash`} keeps the losing clue as a geohash-5 cell (~4.9 km), so a later review can see that there was a disagreement. `homeSource` is still written, derived from the source (`here` → `here`, `typed` → `area`, the rest → `pin`), so older builds keep reading it.

4. **Everything runs on the phone.** Photo GPS, the fix and the reverse geocode never leave the device. The only place stored is the pin's cell ([ADR-0033](ADR-0033-centred-pin-area.md)), plus the ~4.9 km evidence cell. No position is logged.

5. **Existing dogs are not rewritten blindly.** A dry-run audit (`deploy/modal/place_audit.py`) lists every dog whose typed area geocodes more than 5 km from its pin into `notes/r8-place-audit.md`. General runs any fix.

## Alternatives considered

- **Ask every time.** This adds a step for the common case, where camera shots taken now agree with the phone.
- **Trust photo GPS over everything, silently.** That is right for Tim, but wrong when a photo is old and the dog has moved. One question costs one tap and settles both cases.
- **Store the losing clue's exact position.** It is more than a review needs. Geohash-5 is the precision already used for coarse dog locations ([Security § 3](../security.md)).

## Consequences

- The rules and `tools/rules_suite.js` check the new fields: allowed values, the matching confidence, and the evidence shape (a 5-character geohash), and that an update moving the place does not keep the old evidence.
- The Add Dog form, the dog's edit sheet and the map sheet show the chip. A low-confidence place reads CHECK in tomato until someone pins it.
- Dogs from before round 8 have no `placeSource`. They are read through `homeSource` as before.

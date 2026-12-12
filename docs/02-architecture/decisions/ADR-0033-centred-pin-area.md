# ADR-0033: A dog's pin is the spot its person chose (geohash-8), shown with a 200 m circle centred on it

> **Purpose:** Records why map pins went from a coarse cell (geohash-7 street, geohash-6 pet) to the chosen spot, and how the map now shows "around here".
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0023](ADR-0023-dog-map-pins.md) (map pins; its precision is superseded here) · [ADR-0026](ADR-0026-map-v2-picker-clusters.md) (the picker) · [ADR-0028](ADR-0028-dog-walk-and-lasting-pins.md) (lasting pins) · [Data Model § mapPins](../data-model.md#mappinsdogid) · [Security § Privacy commitments](../security.md#privacy-commitments)

## Context

Round 4, from Vortex: *"pin a dog's general location with the area centered around what they've selected. It should be a small 200m radius around the selection but the selection should be centered... currently someone can't even find the dog using our app"*.

Under [ADR-0023](ADR-0023-dog-map-pins.md) a pin was a geohash-7 cell (~150 m) for a street dog and a geohash-6 cell (~1.2 × 0.6 km) for a pet. The picker highlighted that cell's square, and the square was not centred on the chosen spot. The map then drew the dog at the cell's centre moved up to ±30 % of the cell by a hash of its id. For a pet that put the pin up to ~1 km from where its person put it. People could not find dogs from the map.

## Decision

1. **Store the chosen spot as a geohash-8 cell (~38 × 19 m at Indian latitudes), for both kinds.** The pin's centre is within ~21 m of the spot picked: half the cell's diagonal, ~20.5 m at 13°N. `kPinPrecision = 8`; `DogKind.pinPrecision` is 8 for both kinds, so the per-kind split is gone. Every place that cut a cell to the pin's length (register, `DogRepository.updateDetails`/`fixHome`, "I'm with the dog now", the home fix-up, the profile and "Move the pin") now reaches the 8-character cell.
2. **Older pins keep working.** `firestore.rules` accepts length 8 for both kinds, plus the legacy 7 (street) / 6 (pet), so older builds can still place pins. Nothing finer than 8 is accepted. The app reads old pins and draws them at their cell's centre. Opening "Move the pin" on one starts at that centre and saves it at 8 (`pinCellAt`). The visible-area query uses prefixes of 5 characters or fewer and already finds every length.
3. **The pin is drawn at its cell's centre.** Dogs sharing one cell are moved apart by at most ~1.5 m each way (a fixed amount from the dog's id), so each can be tapped. There is no visible jitter.
4. **"Around here" is a 200 m circle centred on the pin** (`kPinAreaMetres`, `circleRing`): a 64-point GeoJSON polygon in metres, so it keeps its ground size as the map zooms.
   - In the picker it replaces the cell square around the map-centre pin.
   - On the map, every unclustered pin gets one from zoom 14, faint, and stronger for the selected dog. Old 6/7 pins get the same circle at their centre.
5. **Honest copy.** Every "~150 m square / ~1 km square, never the exact spot" line now says that the pin marks the spot you choose and others see a 200 m circle around it. This covers the picker, the map-share hints, the pet warning, the walk sheet, Settings and the website's home and privacy pages. Pets add that an owner can pin a park they go to instead of home.

## Alternatives considered

- **Keep coarse cells and draw the circle at the cell centre.** This doesn't fix the complaint: the circle would still be centred up to ~1 km from the chosen spot.
- **Store exact coordinates.** Geohash-8 is already well inside the 200 m the map shows. A float pair is a finer position than the product needs, and the cell keeps the length check in the rules as the one place precision is enforced.
- **Geohash-7 with the circle at its centre.** It is up to ~80 m off the chosen spot, so a 200 m circle is visibly not centred on it.

## Consequences

- **This is a privacy change, made on purpose.** A pin is now ~20 m from the spot chosen, not 150 m or 1 km away. For a street dog that is the street corner it lives on. For a pet it can be a home: the opt-in, the warning sheet and the "pin a park instead" line are the safeguards, and the pet warning now says plainly that pinning your home lets people find it. [Security § Privacy commitments](../security.md#privacy-commitments) and the privacy page are updated.
- **The rules must be deployed before a build with this change ships.** The old rules refuse 8-character cells, so placing a pin would fail.
- Pins already stored stay coarse until their person moves them. They are shown with the same circle at their cell's centre.

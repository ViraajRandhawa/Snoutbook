# 2026-11-21 · Session 005: The pin sits where it was put

> **Objective:** Round 4, Snoutbook 6. Vortex: people can't find dogs from the map. A pin must sit where its person put it, with a 200 m circle centred on it ([ADR-0033](../../02-architecture/decisions/ADR-0033-centred-pin-area.md)).

**Outcome:** Branch `feat/map-centred-area` (PR into `build/round3`). Pins are geohash-8 for both kinds, drawn at the cell's centre with a 200 m circle in the picker and on the map. `firestore.rules` accepts 8 plus the legacy 7/6 and **must be deployed before the build ships**. No deploys and no Firestore writes from this session. CI is the only compile and test check (no Flutter on berry).

---

## What changed

- **Precision** (`core/location/geohash.dart`, `data/map/map_pin.dart`):
  - `kPinPrecision = 8`; `DogKind.pinPrecision` is 8 for both kinds.
  - `legacyPinPrecision` and `isPinCell` handle older pins.
  - `pinCellAt` turns an older pin or an area into the geohash-8 cell at its centre.
  - `newPinFields` writes 8 only.
- **Draw position:** `MapPin.drawnAt` is the cell centre, ±1.5 m from the dog id so dogs in one cell can each be tapped. The ±30 % jitter is gone.
- **The circle:** `circleRing` (64 points, in metres) with `kPinAreaMetres = 200`.
  - The picker draws it around the map-centre pin in place of the cell square (`PickerMapProps.centre`).
  - The map has a new `dog-areas` source under the trail and pins: from zoom 14, faint, and stronger for the selected dog.
- **Start cells:** the profile's Edit picker and "Move the pin" accept a legacy pin and start at its centre, re-encoded at 8, so saving it unchanged doesn't throw. `fixHome` moves a legacy pin to 8.
- **Rules:** `p.cell.size() == 8 || == (street ? 7 : 6)`. `tools/rules_suite.js` checks 8 for both kinds, the legacy 7 street / 6 pet, and refuses 9, 5, 6 street and 7 pet.
- **Copy:** picker, map-share hints, pet warning, walk sheet, Settings, `site/index.html`, `site/privacy.html`. Pets: "you can pin a park instead of home".
- **Docs:** ADR-0033 (ADR-0029 was already taken), the ADR index, Security § Privacy commitments, Data Model § mapPins and the decision log.

## Tests

- `geohash_decode_test`: the new constants, and the size of a geohash-8 cell.
- `map_pin_test`: drawnAt ≤ 3 m from the centre, circle radius and closure, isPinCell, pinCellAt, newPinFields.
- `location_picker_test`: the length is 8, a kind change keeps the cell, and the picked spot vs the stored centre is < 21 m at five Indian cities.
- `dog_map_row_test`: an 8-character pin, and a legacy pin saved as 8.
- `register_wizard_test`.

The bound is 21 m, not 20, because half a geohash-8 diagonal is ~20.5 m at 13°N.

## Left for later

- Deploy `firestore.rules` to dev and prod before the build (General).

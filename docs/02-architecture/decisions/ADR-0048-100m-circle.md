# ADR-0048: "Around here" is a 100 m circle

> **Purpose:** Halves the circle the map draws around a dog's pin, and records why the pin's precision stays as it is.
> **Class:** Permanent · **Status:** Accepted · **Supersedes:** [ADR-0033](ADR-0033-centred-pin-area.md) point 4 (the 200 m circle) and the 200 m in its point 5 copy; the rest of ADR-0033 stands
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0033](ADR-0033-centred-pin-area.md) · [ADR-0047](ADR-0047-place-trust.md) · [Data Model § mapPins](../data-model.md#mappinsdogid) · [Security § Privacy commitments](../security.md#privacy-commitments)

## Context

Round 8, R10, from Vortex: the 200 m circle is too big to find a dog with. People walking to a street dog's pin search an area four times larger than they need to.

## Decision

1. **`kPinAreaMetres` is 100** (`app/lib/data/map/map_pin.dart`). This applies to the picker, the map, the map sheet and every place that draws `circleRing`.
2. **The pin stays geohash-8.** Its centre is within ~21 m of the chosen spot (half the cell's diagonal at 13°N, [ADR-0033](ADR-0033-centred-pin-area.md) point 1). So the chosen spot is always well inside the 100 m circle, and the circle stays visibly centred. Nothing in the rules changes: only cell length is enforced there.
3. **Every line that says 200 m now says 100 m.** This covers the in-app copy (the pet warning, map hints, Settings, About), code comments, the `firestore.rules` comment, the website's home, support and privacy pages, and the Privacy Policy. `grep "200 m"` over the app, rules, site and policy finds nothing.
4. **The pick ranking keeps its own distance falloff.** It scores distance from the scan (about 0.7 at 100 m, 0.2 at 1 km), not the drawn circle. A dog is often a street or two from its pin.

## Alternatives considered

- **A finer pin (geohash-9, ~5 m).** This is not needed: geohash-8 is already inside the circle with room to spare. A finer cell only puts a pet's home more precisely in Firestore.
- **50 m.** At 50 m, a geohash-8 centre (up to ~21 m off) is visibly off-centre, and a GPS fix of 30 to 50 m is common in a lane.

## Consequences

- **This is a privacy change, made on purpose:** others see a smaller area around a pet's chosen spot. The pet opt-in, the warning sheet ("The pin marks the spot you choose, with a 100 m circle around it…") and "pin a park instead" remain the safeguards. The Privacy Policy says 100 m.
- Stored pins do not change. Only the drawn circle does, so there is no migration.

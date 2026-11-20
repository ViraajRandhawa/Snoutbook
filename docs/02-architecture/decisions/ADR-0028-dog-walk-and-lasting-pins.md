# ADR-0028: The dog walk is planned on the phone and drawn as a trail, Apple Maps gives the turns, and street pins no longer expire

> **Purpose:** Records how the Round 3 "dog walk" orders and draws a walk with no street-routing service, and why a street dog's pin stopped expiring.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0023](ADR-0023-dog-map-pins.md) (map pins, partly superseded) · [ADR-0026](ADR-0026-map-v2-picker-clusters.md) (map v2) · [Data Model § mapPins](../data-model.md#mappinsdogid)

## Context

Round 3 asks for a route planner. On the map you pick dogs and get a short walking route past them, from where you are, with its distance and time and a way to follow it. The constraints are free tier only, exact positions never leaving the phone, and the notebook look. The same round's complaint 1 says a pin must be where the dog **lives**, not where a phone happened to be. ADR-0023's 28-day street-pin expiry was designed for sightings.

## Decision

1. **No street-routing service.** None is both free and allowed for an app. The public OSRM demo server's policy forbids app traffic. Hosted Valhalla/GraphHopper/ORS/Mapbox/Google have keys and quotas, and some are paid. Self-hosting a router costs money we don't have. So the app draws a **stylised trail**: straight segments from you past each dog, as a dotted ink line with paw stamps along it, and numbered highlighter badges on the dogs' own photo pins. Turn-by-turn goes to **Apple Maps**.
2. **The order is exact, worked out on the phone.** At most **10** dogs. Held-Karp gives the shortest open walk from your position, in straight lines, over 10 × 2^10 states, and it is instant. The brief suggested nearest-neighbour + 2-opt. Against every order, 2-opt was more than 5 % long on 1 small walk in 20 and up to a third long, so the exact answer is worth its 40 lines (`features/map/application/dog_walk.dart`).
3. **Honest numbers.** The distance is the straight line × **1.3**: city walking is commonly 1.2–1.4 × the straight line. The time uses **75 m a minute** (4.5 km/h). Both are rounded and say "about". Each stop is the centre of the dog's geohash-7 cell, so the card says the dog is "around where the dog lives, within about 150 m".
4. **Apple Maps hand-off.** The unified Maps URL `https://maps.apple.com/directions?destination=…&waypoint=…&mode=walking` (iOS 18.4+) takes the earlier stops as waypoints, in order. It has **no `source`**, so Maps starts from the phone's own location and your position never goes into the link. The walk's start is held only in memory: your rough position, or the first dog if the phone can't find you, and the card says which.
5. **Pets are not stops.** A pet's pin is a geohash-6 area (~1 km) chosen for privacy. Walking "to" it would point at a home.
6. **Street pins no longer expire** (supersedes ADR-0023's 28-day street expiry). A pin is where the dog lives, now set from the place its person names (Snoutbook 2, ADR for the location picker). It stays until the owner turns "Show on map" off, the dog is archived or deleted (the rules remove it in the same write, ADR-0027), or the account is deleted. The app writes no `expireAt` and never fades a pin. The rules still accept an older build's `expireAt` only if it is 27–29 days after `seenAt`. The TTL policy on `mapPins.expireAt` stays, so those older pins still go on time.
7. **A removed dog leaves the map at once.** The phone's pin cache (`pinCacheProvider`) can `forget` a dog. Archive and delete call it, and so does the map when a dog's sheet finds it archived or gone. A stale answer from the cache cannot bring the pin back. Undo and restore call `remember`.

## Consequences

- The trail cuts across blocks; it is a sketch, not a route, and the card points to Apple Maps for the streets. Walking directions with waypoints in Apple Maps are documented in the URL scheme but not yet tried on a phone (for the owner).
- Google Maps on iOS, Android, and Apple Maps before iOS 18.4 are not handled. The app is iOS-first (ADR-0017) and the link opens in Safari when Maps can't take it.
- No new reads or writes: the walk uses pins already loaded.

## Alternatives considered

- **OSRM demo server / openrouteservice free key.** OSRM's demo server forbids app use. ORS needs a key in the app and has a daily quota shared by every user.
- **Nearest-neighbour + 2-opt.** Measured above: noticeably long too often for walks this short, where the exact answer costs nothing.
- **Snapping the trail to OpenFreeMap's street layer on the phone.** That is routing on vector tiles we only have for the screen. It is a lot of code for a sketch that Apple Maps replaces anyway.

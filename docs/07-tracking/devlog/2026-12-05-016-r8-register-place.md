# Devlog 2026-12-05-016: Add dog as routes, one-screen details, place trust

> **Purpose:** Records development session 016 of 2026-12-05 (Snoutbook 18, round 8 stream B: Register + location).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0047](../../02-architecture/decisions/ADR-0047-place-trust.md), [ADR-0048](../../02-architecture/decisions/ADR-0048-100m-circle.md), [ADR-0033](../../02-architecture/decisions/ADR-0033-centred-pin-area.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-05 |
| **Session objective** | Round 8 stream B on `r8/b` into `build/round7`: Add dog as routes (album or camera → details → celebration), the one-screen Details form, place trust (R9, R11) and the 100 m circle (R10). Nothing deployed. |
| **Time spent** | ~1 day (agent, across usage pauses) |
| **Overall project progress** | Round 8 streams A to D in flight; this is B |
| **Confidence level** | Medium: widget, unit and rules tests in CI; no phone has tried the new flow yet |

## Features progressed

- **Add dog is a route.** It is a full-screen route over the tabs. Add dog opens the album (Vortex's pick B). A scan that was none of the dogs opens the camera with its photo. Next pushes the Details form, and Add shows the celebration. Each step swipes back. Done and Open dog close the flow; Add another starts a fresh draft.
- **The Details form is one screen** (spec §3.4):
  - At the top: the photo strip (long-press: Make key, Frame, Remove; NO DOG? tags), then the name, then Street dog or Pet.
  - Place: the place row with the inline conflict question, then the map switch.
  - About the dog: segmented Sex, Age, Ear notch (with an (i) sheet) and Collar; a one-row breed with a GUESS tag; temperament chips; notes.
  - A pinned "Add {name}" button with a +10 chip, at 40% until the form is complete.
  - Removed: the Check step, the step track, the captions and the privacy lines.
- **Place trust** ([ADR-0047](../../02-architecture/decisions/ADR-0047-place-trust.md)). The six sources each have a chip, judged on the phone. The rules check `placeSource`, `placeConfidence` and `placeEvidence`.
- **100 m circle** ([ADR-0048](../../02-architecture/decisions/ADR-0048-100m-circle.md)) in the app and the rules. The site and Settings changes are in streams D and C.
- **Place audit.** `deploy/modal/place_audit.py` is a read-only dry run that writes a Markdown list of dogs whose typed area or area cell is more than 5 km from the pin. General runs it.
- **Images.** `FramedPhoto` and the framer decode at the drawn size.

## Files modified

- App:
  - `features/register/presentation/register_screen.dart` (rewritten), `core/router/app_router.dart` (`/register` root route; the Add dog branch is an empty placeholder).
  - `core/widgets/breed_field.dart`, `core/widgets/key_photo_framer.dart`, `core/location/place_trust.dart`.
  - `features/map/presentation/location_picker.dart`, `data/dogs/*`, `data/map/map_pin.dart`.
  - Tests: `test/register_wizard_test.dart` (new "Add dog flow" group), place trust and controller tests.
- `firestore.rules`, `tools/rules_suite.js`.
- `deploy/modal/place_audit.py` and `test_place_audit.py` (in `modal-jobs.yml`); an `ai-service/app/config.py` comment (`area_cap` reviewed, unchanged).
- Docs: ADR-0047, ADR-0048, the ADR index, data model (`placeSource`, `placeConfidence`, `placeEvidence`), security, decision log.

## Open

- The place-audit dry run on prod (General, with the service account) and fixing Tim from its list.
- The celebration's `points: 0` for adds over the day's 20 is not wired; the form always passes 10.

# ADR-0025: The phone finds the dog first (Apple Vision), the server still decides identity

> **Purpose:** Records which part of identification step 1 moves onto the phone, what the AI service still checks itself, and what happens on phones that can't do it.
> **Class:** Permanent · **Status:** Proposed · **Supersedes:** nothing (amends stage 1 of the [identification pipeline](../../03-ai/identification-pipeline.md) for clients that send a dog box)
> **Up:** [ADR Index](README.md) · **Related:** [API Spec](../api-spec.md) · [Identification Pipeline](../../03-ai/identification-pipeline.md) · [ADR-0014](ADR-0014-client-side-image-compression.md) · [ADR-0024](ADR-0024-ai-on-modal-photos-inline.md)

## Context

Owner, 2026-11-16: "use apple's on device vision model to get our results faster and cheaper by offloading at least one or two small tasks to it". Since [ADR-0024](ADR-0024-ai-on-modal-photos-inline.md) the AI service is one Modal container that scales to zero after 2 idle minutes and is paid from a credit that must never run out. Every request that wakes it costs a cold start (seconds) and credit.

Today every photo goes to the server before the app knows whether it even shows a dog. Stage 1 (detect + gate) then rejects a share of them: no dog, dog too small, too blurry. Those answers need no identity model at all, and iOS has a free, offline detector that finds dogs: Vision's `VNRecognizeAnimalsRequest` (iOS 13+, labels `Dog`/`Cat` with a box and confidence). iOS 17 adds `VNDetectAnimalBodyPoseRequest`, whose joints include nose, eyes and ears, which gives a **face point**: the map's round pins and the key-photo frame both want one, and nothing gives one today.

Agreed with the owner: identity (embedding, search, ranking, bands) and breed stay on the server.

Two facts shape the split:

- **A scan writes nothing on the server** ([api-spec](../api-spec.md#post-v1analyze): "stateless about scans"). A wrong box on a scan can at worst produce a wrong answer for the person who sent it.
- **Indexing writes the identity corpus.** A box from a client is untrusted input; a non-dog in the index would surface in other people's scans.

## Decision

**1. On the phone (iOS 15+), after the photo is normalized ([ADR-0014](ADR-0014-client-side-image-compression.md)) and before anything is sent**, a small Swift helper behind a Flutter method channel looks at the normalized JPEG (no EXIF, so its pixels are exactly what is stored and shown):

- **Is there a dog**: `VNRecognizeAnimalsRequest`, `Dog` observations only. Several dogs: the server's primary-dog rule (highest `confidence × box area`).
- **Too small**: box area < the server's `gate_min_bbox_area` (0.10 of the frame).
- **Too blurry**: the server's Laplacian-variance formula, mirrored exactly (3×3 Laplacian on the luma of the tight crop, padded by `crop_pad_fraction` 0.10, normalized by `sharpness_var_full_scale` 20.0, floor `gate_min_sharpness` 0.15), on the same 1280 px q80 JPEG the server would have received. The app's copies of these four numbers are pinned to `ai-service/app/config.py` by a test in `ai-service/tests/`.
- **Face point**: on iOS 17+, from the body-pose joints: the nose if confident, else the midpoint of the eyes, else of the ears; on iOS 15–16 (or no joint found), a point estimated from the box (horizontal centre, 30% down from its top) marked `source: box`. Normalized `[0,1]`, top-left origin, in the normalized photo's pixels.

**2. Scan (`/v1/analyze`).**

- No dog, too small or too blurry on the phone ⇒ the app shows that answer **at once, with no server call**. The answer screen keeps a "check it anyway" action that sends the full photo the old way, so a Vision miss (black dogs and resting dogs were exactly the server detector's blind spots, BUG-027/029/031) never locks anyone out.
- Dog found ⇒ the app uploads **a square crop around the dog** (box padded 25%, squared on real pixels, native resolution so the blur gate's scale is unchanged) instead of the whole photo, plus a new optional form field `clientDetection` (JSON: `source`, `confidence`, `bbox` normalized within the uploaded image, `frameArea` = box area as a fraction of the original photo).
- The server, when `clientDetection` is present and well-formed, **skips its detector** and gates on the client box: `too_small` from `frameArea`, blur recomputed by the server itself (cheap numpy; the server's verdict wins). **Its cheap check is a dog test that costs nothing extra:** the breed model's forward pass already runs on every scan, and the share of its full ImageNet softmax that falls on the dog classes ("dog mass") is computed from the same logits. Dog mass below `client_box_min_dog_mass` ⇒ the server distrusts the box and runs today's detector cascade on the uploaded image, so a bad box costs the old price, never a wrong rejection. A malformed `clientDetection` is ignored (old path), never a 400.
- A server setting `trust_client_detection` (default on) turns the whole client-box path off with one redeploy; the uploaded crop still contains the dog, so the old path keeps working on it.

**3. Register (`/v1/breed`, `…/index`).**

- The phone checks each photo **when it is added** and tells the registrant at once that a photo shows no dog (or is too small or blurry), instead of after a long upload. The registrant can keep it anyway; the server then judges it as today.
- Photos are **stored whole**, not cropped: they are the dog's profile, and the key-photo frame needs the surroundings. The face point is handed to the key-photo framing as its starting position (the registrant then moves it; the stored `focus` is the registrant's choice).
- **The server's detector always runs on indexing.** No client box is accepted on `…/index`: it writes the corpus, and a corpus entry must pass the same calibrated detector it does today. `/v1/breed` is unchanged.

**4. Fallbacks.** Android, iOS below 15 (none after this change), a Vision error or a timeout (2 s) ⇒ the channel answers "unavailable" and the app behaves exactly as before this ADR: full photo, no `clientDetection`, no face point (the map falls back to the photo centre). Old app builds send no `clientDetection` and get today's path unchanged.

**5. The iOS deployment target goes from 13.0 to 15.0** (Apple requires 15+ from April 2027; Vision's animal request is 13+, body pose 17+ behind `@available`).

## Consequences

- **Faster and cheaper where it matters most:** a photo with no usable dog gets its answer in well under a second and never wakes the Modal container. That is the slowest answer today (it can include a cold start) for the least useful result.
- **Smaller scan uploads:** a dog crop instead of the whole 1280 px frame. The PR measures the size on fixtures; the server-side saving is the detector pass (and the ~480 ms FasterRCNN fallback on dark dogs Vision did find).
- **A second detector can disagree with the first.** Vision's misses become instant false "no dog" answers; "check it anyway" is the release valve, and the server logs `clientDetection` use, dog mass and every fallback, so the two can be compared on real scans before thresholds move.
- **`client_box_min_dog_mass` starts conservative** (a high floor only means more fallbacks to today's path, never a wrong answer) and is lowered after it has been measured on the fixture set.
- **Scan quality numbers mix two detectors:** `detection.quality.dogConfidence` is Vision's when the client box was used; the response says which (`detection.source`, additive field).
- **Native code nobody here can compile.** The PR check does not build Swift. The helper is kept minimal, the Dart side is unit-tested against a mocked channel, and the first TestFlight build is the first compile.
- Identity, breed, bands and every write stay where they were.

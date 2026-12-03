# ADR-0044: The area quiz, the dog board, names on the board, and pushes

> **Purpose:** Records round 7's service side: a scan that picks from the dogs around with no AI ranking, a leaderboard of dogs, every name on the board, and push notifications sent by our own service.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0031](ADR-0031-pack-board.md) · [ADR-0036](ADR-0036-scan-confirmations.md) · [ADR-0038](ADR-0038-pick-the-dog.md) · [ADR-0042](ADR-0042-teaching-on-by-default.md) · [API Spec](../api-spec.md#post-v1analyze) · [Data Model](../data-model.md#dogscoresdogid)

## Context

The owner, 2026-12-02: the AI shouldn't really be used right now. People should see the dogs in their area and get notifications about them. A scan becomes a small quiz in which the person chooses the dog, and their answers train the model in the back. There should be a leaderboard of dogs, and the "a neighbor" option goes, so every name shows. General's design for round 7 fixed the rest (no AI percentages anywhere, geohash-5 is the most the server learns of a place, no Cloud Functions billing). This ADR supersedes the scan-ranking parts of round 6 ([ADR-0038](ADR-0038-pick-the-dog.md) §§ 1–2) for the new scans, and [ADR-0031](ADR-0031-pack-board.md)'s "names hidden by default".

## Decision

1. **`pick=2` scans rank nothing.** The photo is checked for a dog and cropped as before (the crop is the label, [ADR-0036](ADR-0036-scan-confirmations.md)). Nothing is embedded, classified or searched. The receipt lists every active dog of the 9 cells, other people's pets only with a pin, capped at `AREA_PICK_CAP` (3000), not cut at random. Each dog is unscored (`score` and `breedAgreement` null; `topDogId`, `topScore` and `modelId` null; `mode: 'area'`). The answer is `{detection, pipelineVersion, confirmation}`: no match, no breed, no score. The app ranks the options by distance on the phone. `pick=1` and the matching code stay, unused by this build.
2. **Labels are unchanged.** A pick is stored as a `scanConfirmations` answer with its crop, under the round 6 rules (`trainingOk`, default on per [ADR-0042](ADR-0042-teaching-on-by-default.md); review; retention). The rules now accept an area pick of a dog outside the receipt's area if the dog is the picker's own or one they met (`meets/{uid}_{dogId}` exists), always without numbers.
3. **A pick is a meet and a dog-board count.** `POST /v1/meets` after a `pick=2` scan needs the caller's stored "yes" for that dog on that scan, and no score check. It records the meet (once per person per dog, [ADR-0031](ADR-0031-pack-board.md)), and the count `dogScores/{dogId}` gets at most once per person per dog per India day. Nothing counts for the picker's own dog or for an archived or inactive dog. The answer adds `dog: {weekPickers, firstThisWeek}` (people other than the caller this week), from `dogScanDays`.
4. **The dog board holds no place.** `dogScores` is `{scans, weekKey, weekScans, name, kind}`. The app builds its area tab from the map pins it already reads, so a pet with its pin off shows by name only. Clients can read it and never write it. The daily recount keeps name and kind current, deletes the scores of archived and gone dogs, deletes scan days after 8 days and push limits after 2. A deleted account's scan days are therefore gone within 8 days.
5. **Every name shows.** `scores/{uid}.name` is always written: the display name, else the pseudonym the app derives from the uid (one algorithm, tested on both sides). The first write after this build replaces `showName` with `hadHiddenName: true` where the name had been hidden, so the app can tell that person once. `PUT /v1/board/me` refreshes the name and ignores an old build's `showName`.
6. **Pushes go out over FCM HTTP v1 from the AI service.** It uses the Admin SDK and the service accounts it already holds, plus one IAM role (see Consequences): no Cloud Functions, no new billing.
   - `nearNew_<gh5>`: once, when a dog's first checked photo makes it searchable.
   - `nearSeen_<gh5>`: after a counted pick, at most once a day per topic.
   - Dog scanned, sent to the owner's own tokens: after a counted pick, at most once a day per dog, only if their `dogScanned` switch is on.

   The cell is the first five characters of the dog's own map pin, so a dog without a pin is never announced by place. The phone subscribes to its 9 cells and its location never reaches the service. Each push carries only `{type, dogId}` plus a title and body, and never says who scanned or where. Tokens FCM reports as dead are removed. Sending runs after the response (`BackgroundTasks`) and never fails a request. `PUSH_ENABLED=false` sends nothing.
7. **Records and rules.**
   - `pushTokens/{uid}` is `{tokens ≤ 10, dogScanned, updatedAt = request.time}`. The owner can read, write and delete it, and nobody else can. The upkeep job deletes a gone account's tokens after a day.
   - `dogScanDays` and `pushLimits` are service-only.

## Consequences

- The AI still runs the dog detector on every scan (the crop gate). Embedding happens only offline, for training.
- **Sending needs one more IAM role.** Both AI service accounts hold only `roles/datastore.user` ([ADR-0032](ADR-0032-ai-service-on-berry.md)), so every push fails with 403 (logged, harmless) until General has `Firebase Cloud Messaging API Admin` added to both.
- iOS gets no token until the owner uploads an APNs key to Firebase and the app gets the Push capability (`review/apns-setup.md`). Android works without it.
- FCM topics are open to any install of the app, so anyone can follow any cell. A topic only names dogs whose pins every signed-in user can already see.
- Two picks racing can both send a limited push, or both be "first this week". Both are rare and harmless.
- The store listing, App Review notes and privacy policy must stop describing AI matching and the hidden name, and must describe notifications (drafts in `review/r7-texts.md`).

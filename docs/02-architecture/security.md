# Security & Privacy

> **Purpose:** Defines authentication, authorization, the trust boundary around the AI service, privacy commitments, and abuse handling for V1.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Backend](backend.md) · [API Spec](api-spec.md) · [Data Model](data-model.md) · [ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)

Security posture for V1: **small attack surface over sophisticated defenses.** No custom auth, no tokens we mint ourselves, no admin UI.

> **Amended 2026-07-15 by [ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md), and again 2026-11-13 by [ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md):** V1 has one user-to-user surface: comments on dog profiles ([F-016](../05-planning/features/F-016-dog-comments.md)), which replaced the breed chat rooms. It exposes **people, in their own words, to each other**, so it is kept small by construction (no replies, no DMs, no user profiles, no counts) and carries a mandatory moderation floor. See [User-generated content](#user-generated-content-dog-comments).

## Authentication

> **Rewritten 2026-12-11 for Supabase** ([ADR-0049](decisions/ADR-0049-supabase.md)); Firebase is read-only until deletion and its rules are no longer the boundary. Duet test pass L36.

- **Users:** Supabase Auth: email and password, Sign in with Apple, Google. No guest accounts, one account per email ([ADR-0050](decisions/ADR-0050-no-guests-one-account.md)). Email links (confirm, reset, change) open `site/account-link.html`; the token stays in the URL fragment and is used only when the person presses the button. Confirming an email sets the password typed there (twice), so whoever pre-registered an address with their own password loses it to the mailbox owner. Signed-out people can browse but not write ([ADR-0051](decisions/ADR-0051-signed-out-read-only.md)).
- **App → database:** PostgREST and Realtime with the publishable key plus the person's access token; everything below is enforced in Postgres.
- **App → AI service (berry):** the person's Supabase access token on every call, checked against the project's JWKS (`ai-service/app/admin/supa/auth.py`) with per-uid rate limits ([API Spec](api-spec.md#conventions)).
- **AI service → database/storage:** the service role (direct Postgres connection and the storage API), held on berry only ([Environments & Secrets](../04-engineering/environments-and-secrets.md)).

### The trust boundary

```
untrusted: Flutter app, site pages (any client can be modified or replaced by curl)
──────────────────────────────────────────────────────────────────────────────────
trusted:   Postgres (RLS, column grants, SECURITY DEFINER RPCs, triggers) · AI service
```

Consequences: the database stands alone (assume a hostile client speaking raw PostgREST with a valid token); the AI service validates every input (image size/format, ids exist, the caller owns them) because a valid token does not make a request honest; the service is the **only** writer of embeddings, photo checks, holds and the moderation state.

## Authorization (Postgres)

Canonical: the migrations in `supabase/migrations/` and the [Data Model](data-model.md). The shape of it:

- **RLS on every table.** Clients get the tables they need by column grant, not table grant, where some columns are not theirs to see (e.g. `dog_photos` without the image bytes). New tables start with no client grants (`alter default privileges`).
- **Writes that span tables go through SECURITY DEFINER RPCs** with a fixed `search_path` and EXECUTE granted by name (`register_dog`, `add_dog_photo`, `submit_pick`, `delete_my_account`…). No function is callable through PUBLIC; `26_advisor_hygiene.sql` keeps it so.
- **Triggers stamp what a client must not choose:** ids of the author, timestamps, a comment's author name, a dog's registrant and key photo.
- **Clients delete nothing they could use to erase evidence:** no client deletes on meets, adds, scores, reports or pending meets; comments are tombstoned; clients may delete their own unattached uploads in storage, never a file a dog's photo row points at.
- **Daily caps** per person in the database (`over_daily_cap`, error P0429) on registrations, photo uploads, profile pictures, comments, reports and blocks; the AI service rate-limits scans per uid.
- **Dogs are public; comments, scores and names are readable signed out only as far as [ADR-0051](decisions/ADR-0051-signed-out-read-only.md) says**; reports, scan receipts, photo checks, holds, push devices, crash reports (`app_errors`) and ops tables have no client read at all.
- **Realtime** sends a subscriber only rows its RLS lets them read; a delete event carries only the primary key, so clients re-read rather than trust it.
- **Storage:** `dog-photos` (public read, uploads through the AI service's checks), `dog-photos-held` (private: held, refused and deleted dogs' photos), `avatars` (public; a reported or orphaned one is moved or swept).

Tested hermetically: pgTAP in `supabase/tests/` and the pytest DB tests, both against a real local Supabase in CI (`.github/workflows/db.yml`), plus `supabase db lint`.

## Privacy commitments

1. **Dogs are public; people are not.** A profile exposes at most a registrant's display name — never email, UID linkage lists, or activity ([ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)).
2. **EXIF (incl. GPS) is stripped client-side** from every uploaded image ([ADR-0014](decisions/ADR-0014-client-side-image-compression.md)).
3. **Location is coarse by construction:** geohash precision 5 (≈ 4.9 km) + free-text area label, optional, on dogs only. How a dog's place was found (`placeSource`, `placeConfidence`, and a geohash-5 `placeEvidence` when two clues disagreed) is judged on the phone; photo GPS and the phone's fix never leave it ([ADR-0047](decisions/ADR-0047-place-trust.md)). Scanner geohash sent to `/v1/analyze` is used to choose and rank dogs and is discarded. For a `pick=1` scan the service keeps a `scan_receipts` row (account id, up to 200 nearby dogs' ids and scores) for 24 h, readable by no client ([ADR-0038](decisions/ADR-0038-pick-the-dog.md)). Those ids roughly place the person, so it is bounded by its expiry (`expire_confirmations`, every six hours, in an app the spend guard does not stop) and no location history is built from it. The pick itself keeps counts, the picked dog and the model's guess. The one finer position is the dog map's pin ([ADR-0023](decisions/ADR-0023-dog-map-pins.md), precision from [ADR-0033](decisions/ADR-0033-centred-pin-area.md)): **the spot the dog's person chooses**, stored as a geohash-8 cell (≈ 38 × 19 m) and shown to others with a 100 m circle centred on it ([ADR-0048](decisions/ADR-0048-100m-circle.md)). A street dog's pin no longer expires since [ADR-0028](decisions/ADR-0028-dog-walk-and-lasting-pins.md). A pet is on the map only after its owner opts in past a warning that says a home pin lets people find the home, and the owner can pin a park instead. The database rejects anything finer than 8 characters (older builds' 7 for a street dog and 6 for a pet are still accepted), and the phone reduces the spot to the cell before anything is sent. Your own position on the map is drawn on the phone and never sent; the dog walk starts from it in memory and its Apple Maps link has no start point. Typing an area for a dog sends that text to the phone's geocoder (Apple or Google); the point it returns stays on the phone and only the cell is stored ([ADR-0026](decisions/ADR-0026-map-v2-picker-clusters.md)).
4. **Scan history is private** to the scanner.
5. **Bystanders in photos:** capture guidance says fill the frame with the dog; matching uses the detector crop. Full photos are still stored — an accepted V1 limitation ([known-limitations](../07-tracking/known-limitations.md)); user-facing guidance is the mitigation.
6. **Crash reports** (`app_errors`) carry the error text, scrubbed of emails and tokens on the way in, and the app's route pattern, OS and build; deleted after 30 days. A signed-in report carries the account id; a signed-out one a random per-install id instead (never linked to an account) and a 6-digit network hash keyed afresh each day, used only for its caps (`20261215100000_app_errors_signed_out.sql`).
7. **Safety disclaimer:** interaction advice is general guidance; the app states it plainly (S-11 links, first-run). Content rules: [Breed Knowledge Base](../03-ai/breed-knowledge-base.md).

## User-generated content (dog comments)

Added by [ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md) for chat; since 2026-11-13 it covers comments on dog profiles ([ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md)). Comments, and the name and notes on a dog profile, are the only free text one user writes for others to read, so they carry obligations nothing else in V1 does. App Store guideline 1.2 sets the bar.

**The moderation floor — ships *with* the feature, never after it:**

| Control | V1 implementation |
|---|---|
| **Report** a comment, a dog profile, a photo or a profile picture | Writes a `reports` row with a reason and a snapshot of the text; write-only from clients. Enough reports from established accounts (`app_limits`), or one from a trusted reviewer, hold a photo or avatar until reviewed. Maintainer triages by hand, daily while in review and live (Apple expects action within 24 h). The Modal job `report_alerts` emails reports@ within 30 min of each new report: reason, kind and ids only, never the snapshot or who is involved (`deploy/modal/report_alerts.py`) |
| **Block** a person | a `blocks` row (only the blocker sees it); a **client-side mute**: blocked people's comments are hidden from the reader. It is not a relationship and the blocked person is not told |
| **Delete own** comment | Author only; writes a `deletedAt` tombstone (body cleared, row kept so report trails survive) |
| **Word filter** | On the device, before sending: slurs and obvious abuse in English and Hindi/Hinglish, Latin and Devanagari script (`comment_filter.dart`). Whole words, plus a short list of strings no innocent word contains |
| **Comment rules** | Shown before a first comment; nothing posts until the person taps Agree. Includes the contact email |

**Honest V1 limitations** (mirrored in [known-limitations](../07-tracking/known-limitations.md)):

- **The filter is a speed bump.** It runs on the device, so a modified client skips it, and creative spelling gets past it. No spam or CSAM scanning. Moderation is one human reading reports; the [revisit triggers in ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md#reversibility) are the exit.
- **No age gating.** Nothing verifies a poster is an adult.
- **Display names are user-chosen and unverified**, so impersonation is possible.
- **Users can post personal details.** The rules say not to; nothing enforces it.

## Data deletion

Account deletion (F-014): the app asks berry to remove the profile picture's file and, for Apple accounts, to revoke the Apple token; then `delete_my_account()` deletes the auth user, and the foreign keys and triggers do the rest ([ADR-0043](decisions/ADR-0043-account-leftovers.md)): profile, consent, blocks, scans, meets, adds, scores, confirmations, quota, push devices and crash reports go; their dogs and photos lose their attribution and their map pins; **their comments are cleared and tombstoned as "a neighbor"**; open reports keep their ids until handled, a settled one loses them. Dogs and their photos persist: they are community identities, not user content. The deletion screen and `site/delete-account.html` say both.

Comments are removed, not de-attributed as chat messages were: a comment under a dog has no conversation around it to leave holes in ([ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md)). The row stays as a tombstone so a report made earlier still points at something.

## Abuse cases considered (V1 answers)

| Abuse | V1 answer |
|---|---|
| Junk/prank registrations (not-a-dog, offensive names) | Quality gate blocks dog-less photos at registration; names ≤ 40 chars; a dog's name and notes go through the word filter in the app, and with its place and breed again in the database (`tg_dog_words`); any signed-in user can report a dog profile (F-016); maintainer archives via Admin |
| Scraping public dog data | Accepted for V1 (it's public by design); no enumeration API is exposed by the app |
| Token replay from a modified app | Tokens are short-lived, per-user; rate limits per uid at the service (`RATE_LIMITED`) and daily caps in the database cap damage |
| Oversized/malformed uploads | Size and type limits in the AI service and the storage buckets; images are vouched for by the service's photo checks before a row may use them |
| Poisoning matches (registering someone's photo as a different dog) | Low incentive at pilot scale; duplicate-guard surfaces existing matches during registration; accepted residual risk (R-registry) |
| **Abuse/harassment in comments** | Report + block + delete-own + word filter + comment rules ([above](#user-generated-content-dog-comments)); maintainer triages `reports/` by hand |
| **Comment spam / flooding** | The database caps a comment at 500 chars, stamps its author, and caps comments per person per day (P0429). Maintainer cleanup and the ADR-0021 revisit triggers beyond that |
| **Personal details posted in a comment** | The rules say not to; report removes; nothing prevents. Unverified display names mean impersonation is possible |
| **Comments telling people a street dog is safe** | A rule says not to; "Unsafe advice about a dog" is a report reason; ADR-0021 revisit trigger (c) |
| **Enumerating reports to find reporters** | `reports` is client **write-only**: no select grant or policy for any client role |

## Secrets inventory

No secrets ship in the app or the site: the Supabase publishable key is public by design (RLS is the boundary). Service side, on berry only: the service role key and database connection for the AI service, the Apple sign-in key for token revokes. Release signing and deploy credentials live in the GitHub Environment `release`, behind Vortex's approval. Full table: [Environments & Secrets](../04-engineering/environments-and-secrets.md).

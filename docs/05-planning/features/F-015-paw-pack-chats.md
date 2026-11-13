# F-015: Paw Pack Chats

> **Purpose:** Specifies breed-scoped chat rooms — the one place in Snoutbook where people talk to people — and the moderation floor that is inseparable from them.
> **Class:** Living · **Status:** Superseded by [F-016](F-016-dog-comments.md) on 2026-11-13 ([ADR-0021](../../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md)); chat code removed. Kept as history
> **Milestone:** [M1](../milestones/M1-registration.md) · **Priority:** P1 · **Complexity:** L · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [ADR-0018](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) · [Security § UGC](../../02-architecture/security.md#user-generated-content-paw-pack-chats) · [Data Model](../../02-architecture/data-model.md#chatroomsroomid) · [F-002](F-002-accounts-and-auth.md)

## Purpose

Give people caring for the same breed a place to talk to each other in-app — the need the owner identified while beta testing. Replaces the beta's browse-all community dog directory, which was [drift from scope](../../01-product/scope-v1.md) and which the owner read as a privacy problem.

Serves [Principle 4](../../01-product/product-principles.md#4-indies-are-first-class) directly: an "Indie Pack" room treats street mixes as a community with a name, not an "unknown breed" fallback.

## User story

As someone who looks after an Indie, I want to talk to other people looking after Indies — to ask what worked, warn about a sick dog on the street, or just not feel alone about it — without joining a social network or giving anyone an audience.

## Scope

**In:** seeded breed room list (S-12); a room's chronological message list (S-13); post a message; delete own message; report a message; block a person; visible code of conduct (S-14); empty/loading/error/offline states; blocked-author filtering; tombstone rendering.

**Out:** DMs; user-created rooms; per-dog comments; reactions/likes/counts; typing indicators; read receipts; push notifications ([scope-v1](../../01-product/scope-v1.md) — still out); image/media messages; message editing; automated content filtering; moderator UI (maintainer uses Admin at pilot scale); message search.

The **Out** list is not a backlog — items on it are forbidden by [ADR-0018](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md)'s invariants and each needs its own ADR to enter.

## Dependencies

- **Requires: [F-002](F-002-accounts-and-auth.md) — real Firebase Auth.** Hard blocker, not soft: a UGC surface must attribute messages, and `FakeAuthRepository` ([TD-BETA-AUTH](../../07-tracking/tech-debt.md)) cannot. Enabling Anonymous auth is a **console action outside the codebase**; until then this feature is built, tested, and dark.
- Requires: `breeds/{breedId}` for `breedId` linkage (soft — rooms render without it)
- Required by: nothing. Chat is deliberately a leaf ([Principle 3](../../01-product/product-principles.md#3-the-scan-is-the-product): nothing may depend on chat, so chat can always be deleted)

## UX references

S-12 (room list) · S-13 (room) · S-14 (code of conduct) — [screens.md](../../01-product/screens.md)

## Tasks

- [x] **F015-T1** — Data layer: `ChatRoom`/`ChatMessage` models, `ChatRepository` (rooms stream, messages stream, post, delete-own, report, block) *(M)*
- [x] **F015-T2** — Room list screen (S-12): seeded rooms, cozy cards, empty/error states *(S)*
- [x] **F015-T3** — Room screen (S-13): chronological messages, composer, own-message affordances, tombstone rendering, blocked filtering *(L)*
- [x] **F015-T4** — Moderation floor: report sheet (reason enum + body snapshot), block/unblock, delete-own, code of conduct (S-14) *(M)*
- [x] **F015-T5** — Firestore rules: room read-signed-in, message create `authorId == uid` + length caps, update denied, delete author-only, `reports` write-only, `blocks` owner-only *(M)*
- [x] **F015-T6** — Seed script + room set (`tools/seed_chat_rooms.js`) *(S)*
- [x] **F015-T7** — Tests: repository fakes via provider override, tombstone + blocked-filter rendering, `authorId == uid` enforcement *(M)*
- [x] **F015-T8** — **Anonymous auth enabled in the console** (2026-07-15, owner) + `FirebaseAuthRepository` wired. Rules deployed, rooms seeded, first real message posted end-to-end on web *(S)*
- [x] **F015-T9** — Rules tested against the Firebase **emulator**: `tools/rules_suite.js` (`npm run test:rules` in `tools/`, via `firebase emulators:exec`) — 75 hermetic checks covering the whole access table, chat incl. AC3/AC5 plus new cases the live probe couldn't try (ghost-room posts, tombstone re-delete, report amend/retract). In the gates; repays [TD-CHAT-RULES](../../07-tracking/tech-debt.md) *(M)* — done 2026-07-17
- [ ] **F015-T10** — Field test: does anyone actually post? Empty rooms are the likeliest failure mode *(M)*

## Acceptance criteria

- [x] AC1: Signed-in user opens Paw Pack Chats → sees seeded rooms → opens one → sees messages oldest→newest → posts → their message appears with their display name. *(Verified live in Chrome against `pawid-app-dev`, 2026-07-16.)*
- [ ] AC2: Author deletes own message → renders "message deleted" for everyone; body is gone from Firestore; the row and any report trail survive.
- [x] AC3: User reports a message → `reports/` doc written with a body snapshot → **the reporter cannot read `reports/` back** — verified live (2026-07-16) *and* against the emulator (2026-07-17).
- [ ] AC4: User blocks an author → that author's messages disappear from the blocker's view only; no signal reaches the blocked user; unblock restores.
- [x] AC5: A modified client cannot post as another uid, cannot post > 1000 chars, cannot edit any message, and cannot delete someone else's — verified live (2026-07-16) *and* against the emulator (2026-07-17).
- [ ] AC6: Code of conduct is reachable from every room and stated before the first post.
- [ ] AC7: **Invariant test** — no reaction, like, count, follower, user-profile link, or DM entry point exists on any chat surface ([ADR-0018](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) invariants).
- [ ] AC8: Signed-out/offline → honest state with retry, never a crash or an empty room that looks like silence.

## Definition of Done

Standard DoD + AC5 and AC3 verified **against the emulator, not by reading the rules** (F015-T9) + the code of conduct copy reviewed by a human before any tester sees it.

## Risks & mitigations

- **Empty rooms** are the most likely outcome at pilot scale — a chat room with nothing in it reads as a dead product. Mitigation: few rooms (5, not 30) so activity concentrates; F015-T10 measures honestly; [ADR-0018](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) trigger (c) deletes the feature if rooms stay empty.
- **Moderation load on a solo maintainer** → ADR-0018 trigger (a): shrink rooms or go read-only.
- **No server-side rate limit** ([ADR-0004](../../02-architecture/decisions/ADR-0004-firebase-backend.md): no Functions) → a modified client can flood a room. Accepted at pilot scale; client throttle only; maintainer cleans up.
- **Safety advice in chat contradicts [Principle 2](../../01-product/product-principles.md#2-safety-before-delight)** — a stranger telling another stranger a specific street dog is "safe" is the exact harm the product refuses to do itself. The `unsafe-advice` report reason exists for this; the code of conduct names it.
- **This feature enlarges the privacy surface** it was asked to shrink ([ADR-0018 Context](../../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md#context)). Removing the dog directory did not make dogs private; adding chat exposes people. Both facts are the owner's, on the record.

## Expected outcome

Caretakers of the same breed have one honest, moderated, low-mechanic place to talk — and if they don't use it, we find out cheaply and take Principle 1 back.

# ADR-0018: Paw Pack Chats — breed chat rooms enter V1; the community dog directory leaves

> **Purpose:** Records the decision to add breed-scoped chat rooms ("Paw Pack Chats") to V1 and to remove the browse-all community dog directory, and the reasoning that reconciles this with Principle 1.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Scope V1](../../01-product/scope-v1.md) · [Product Principles](../../01-product/product-principles.md) · [ADR-0012](ADR-0012-public-read-dog-profiles.md) · [Security](../security.md) · [F-015](../../05-planning/features/F-015-paw-pack-chats.md)

## Decision

V1 gains **Paw Pack Chats**: a fixed set of breed-scoped chat rooms where people caring for the same breed can talk to each other in-app. The beta's browse-all **community dog directory is removed**; `My Dogs` returns to listing only dogs the signed-in user registered, as [Scope V1](../../01-product/scope-v1.md) always specified.

This ADR **explicitly amends [Principle 1 "Identity, not social"](../../01-product/product-principles.md#1-identity-not-social)** and the [Security](../security.md) posture line "no user-to-user interaction surface". Per Principle 1's own clause — *"in V1 or in any feature that quietly reintroduces them"* — this is the non-quiet path: the violation is named here, bounded here, and the boundary is testable.

## Context

Two forces met in the same session (2026-07-15), both from beta testing:

1. **The directory felt wrong.** The beta's "Community dogs" screen lists every registered dog to every user. The owner read this as a privacy problem. Strictly it was a **spec drift**, not a leak: [Scope V1](../../01-product/scope-v1.md) only ever sanctioned "Minimal lists: My Dogs (registered by me) and Scan History (my scans)". The beta repurposed `my_dogs_screen.dart` into a browse-all directory that no scope line authorized.
2. **The owner wants people who care for the same breed to be able to talk.** V1 to date has no human-to-human surface at all, by [Security](../security.md) posture and Principle 1.

What forces the decision now: the directory is being deleted this session, and something must occupy that slot in the product's mental model. Doing (1) without (2) is a pure subtraction; the owner's decision is that the slot becomes conversation between caretakers rather than surveillance of dogs.

An honest note recorded for the future reader: **removing the directory does not make dog data private.** [ADR-0012](ADR-0012-public-read-dog-profiles.md) stands — dog documents remain public-read (`allow read: if true`), reachable by scan and by direct ID. The directory's removal deletes a *browse surface*, not an *access grant*. Anyone who expects privacy from this change will be wrong; that is why it is written down here rather than implied.

Equally honest: chat rooms **increase** the platform's total privacy and safety surface rather than reducing it. A dog directory exposes dogs; a chat room exposes people, to each other, in their own words. This decision accepts a larger and more human risk in exchange for a capability, and the moderation floor below is the price of admission — not a nicety.

## Alternatives considered

### Option A — Breed-scoped chat rooms, fixed room set, moderated (chosen)

- **Pros:** Rooms are *topics*, not *people* — there is no profile, no follower, no feed, and no engagement metric to farm, which keeps the Principle 1 violation narrow and legible. A fixed, seeded room set means no user-created spaces to police. Serves a real need the owner observed. Breed is already a first-class concept ([Breed Classification](../../03-ai/breed-classification.md)), so rooms need no new ontology.
- **Cons:** Real UGC: abuse, spam, PII disclosure, minors, and store-policy obligations (report/block are mandatory, not optional). Adds a maintained surface to a solo-maintained product ([Principle 8](../../01-product/product-principles.md#8-simple-enough-to-maintain-alone)). Requires real auth, which V1 does not yet have enabled.

### Option B — Keep the directory, add no chat (rejected)

- **Pros:** Zero new surface; V1 stays exactly as scoped; no principle amended.
- **Cons:** Leaves an unscoped browse-all directory the owner explicitly objects to; answers the "let caretakers talk" need with nothing.

### Option C — Remove the directory, park chat in Future Ideas (rejected)

- **Pros:** Restores spec perfectly; defers all UGC risk; cheapest.
- **Cons:** The owner's decision, made with the trade-offs in front of them, is to build it now. Deferral was offered explicitly and declined.

### Option D — Per-dog comment threads (rejected, and worth recording)

- **Pros:** Superficially closer to "the dog is the subject".
- **Cons:** This is the version that *would* gut Principle 1 — comments on a dog's profile are an audience mechanic attached to an identity, exactly what the principle forbids. Breed rooms keep conversation off the dog's profile. Recorded here so it is not re-proposed as "the smaller version of chat".

## Trade-offs accepted

- **A named principle amendment.** Principle 1 is no longer absolute: humans get a place to talk. It is narrowed, not deleted — see the invariants below.
- **A permanent moderation obligation** on a solo maintainer, in exchange for the capability.
- **A larger human-privacy surface** than the directory it replaces, mitigated by pseudonymous display names and no DMs.
- **Chat is gated on real auth** ([TD-BETA-AUTH](../../07-tracking/tech-debt.md)) — a console action outside the codebase. The feature ships dark until that switch is flipped.

## Reasoning

Principle 1's target is *audience mechanics*: feeds, likes, followers, comments-on-identity, engagement loops. Its purpose is that **a dog's profile is about the dog**. Breed rooms leave the dog's profile untouched — no comment box appears on any dog. What is added is a room named after a breed, containing messages, with no scores attached to anyone.

The invariants that keep this bounded, and which [F-015](../../05-planning/features/F-015-paw-pack-chats.md) must test:

1. **No likes, reactions, follower counts, or any visible engagement number** on a message or a person.
2. **No user profiles** — a display name renders; it is not a tappable destination.
3. **No DMs** — every message is in a public breed room. Block is a client-side mute, not a relationship.
4. **No feed and no ranking** — rooms are chronological; nothing is algorithmically surfaced.
5. **No comments on dog profiles, ever** — Option D stays rejected.
6. **Rooms are seeded, not user-created** — the space of rooms is a curated constant.

[Principle 2 "Safety before delight"](../../01-product/product-principles.md#2-safety-before-delight) then dictates the moderation floor: report, block, delete-own, and a visible code of conduct ship *with* the feature, not after it. A chat surface without a report button is a store rejection and, more importantly, a person with no recourse.

[Principle 3 "The scan is the product"](../../01-product/product-principles.md#3-the-scan-is-the-product) constrains placement: chats are a peer of the scan on Home, never ahead of it, and never a launch destination.

## Consequences & long-term implications

**Easier:** the "caretakers of the same breed" need has a home; the directory drift is corrected; `My Dogs` finally matches its filename and its scope line.

**Harder / newly owed:**
- [Security](../security.md) loses its "no user-to-user interaction surface" simplification and gains a UGC section (rules for `chatRooms`, `messages`, `reports`, `blocks`).
- [Data Model](data-model.md) gains four collections.
- **Real auth becomes load-bearing**, not deferred: messages must be attributable. `FakeAuthRepository` cannot back this feature.
- A moderation queue exists conceptually from day one; at pilot scale it is us reading `reports/` by hand. It does not stay that way if the pilot grows — the trigger to revisit is below.
- Store review now includes UGC scrutiny on both platforms ([Release Checklist](../../06-operations/release-checklist.md)).

**Foreclosed:** per-dog comments; user-created rooms; DMs. Each would need its own ADR and would face this one's invariant list.

## Reversibility

**Reversible with effort.** The feature is removable (delete routes, screens, collections, rules) but published messages must be assumed read, screenshotted, and copied — reversal protects only future conversation, exactly as [ADR-0012](ADR-0012-public-read-dog-profiles.md) reasons about published dog data. The principle amendment is the part that is hard to walk back: once humans have an in-app voice, removing it reads as a takeaway.

**Revisit triggers:** (a) moderation load exceeds roughly one hour a week for the solo maintainer, or any single serious safety incident — the room set shrinks or chat goes read-only; (b) a store rejects the UGC surface — moderation rises to the store's bar or the feature is pulled; (c) the pilot shows rooms sit empty — delete it and take the principle back.

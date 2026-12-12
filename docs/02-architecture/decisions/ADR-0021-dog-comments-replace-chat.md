# ADR-0021: Comments on dog profiles replace Paw Pack Chats

> **Purpose:** Records the decision to remove the breed chat rooms and put comments on dog profiles in their place, and the limits that keep comments from becoming a social feed.
> **Class:** Permanent · **Status:** Accepted · **Supersedes:** [ADR-0018](ADR-0018-paw-pack-chats-in-v1.md) (its chat decision; the removal of the community dog directory stands)
> **Up:** [ADR Index](README.md) · **Related:** [F-016](../../05-planning/features/F-016-dog-comments.md) · [Security § UGC](../security.md#user-generated-content-dog-comments) · [Data Model](../data-model.md#dogsdogidcommentscommentid) · [Scope V1](../../01-product/scope-v1.md) · [App Store runbook](../../06-operations/store-submission/app-store-runbook.md)

## Decision

Paw Pack Chats (F-015) is removed: the rooms, the screens, the `chatRooms` collection and its rules. In its place, a signed-in user can leave a **comment on a dog's profile**. Comments are listed oldest first under the dog, and anyone signed in can read them.

The moderation floor moves with the feature and grows to meet App Store guideline 1.2:

- **Report** a comment, or the dog profile itself, with a reason. Reports go to the write-only `reports/` collection.
- **Block** a person. A client-side mute: their comments are hidden from you and they are not told.
- **Delete your own** comment. It becomes a tombstone that reads "Comment deleted."
- **A word filter** on the device stops slurs and obvious abuse before a comment is sent.
- **The comment rules** are shown once before someone's first comment, and they must agree before it posts. The rules include a contact email.

[ADR-0018](ADR-0018-paw-pack-chats-in-v1.md)'s removal of the browse-all community dog directory is not affected and stays in force.

## Context

- **Chat cost more than it returned.** The owner's call on 2026-11-13: too much work for too little payoff. Thirteen rooms had to be seeded, kept tidy and moderated, and a pilot-sized user base was never likely to fill them. That is ADR-0018's revisit trigger (c), empty rooms, met by judgement before the pilot proved it.
- **App Store review needed more than chat had.** The 2026-11-13 store audit found guideline 1.2 only partly met: no terms before posting, no way to report a dog profile, no filter for objectionable text, no contact details in the app. That is ADR-0018's revisit trigger (b). Bringing chat up to that bar was more work than building a smaller surface to that bar from the start.
- **People still need somewhere to say what they know about a dog.** "She was fed at the corner shop this morning" or "he limps on the left leg" belongs with the dog, where the next person who scans it will see it.

## Alternatives considered

### Option A — Comments on dog profiles, with the moderation floor (chosen)

- **Pros:** One surface instead of thirteen rooms. Talk stays attached to the thing people here share, a dog. Nothing to seed. An empty comment list under a dog is normal; an empty room is a failure.
- **Cons:** Reverses ADR-0018 Option D, which rejected per-dog comments as an audience mechanic on an identity. The invariants below are what answer that.

### Option B — Keep chat and raise it to the guideline 1.2 bar (rejected)

- **Pros:** No feature churn.
- **Cons:** The same moderation work as Option A plus seeding, room upkeep and the empty-room risk. It keeps the part the owner judged not worth it.

### Option C — Remove chat and add no user text at all (rejected)

- **Pros:** No user-generated content, so guideline 1.2 does not apply.
- **Cons:** Loses the one thing chat was for: people sharing what they know about a dog. Dog profiles are still user content, so reporting a dog is needed either way.

## Why Option D's objection no longer holds

ADR-0018 rejected per-dog comments because comments on an identity invite an audience: likes, counts, a reason to perform. That risk comes from the mechanics around comments, not from comments as such. Every mechanic that would make one is ruled out below, so a comment is a note left on a dog for the next person, not a post.

## Invariants (what keeps comments from becoming a feed)

1. **No likes, reactions or counts** on a comment, a person or a dog. No "12 comments" badge anywhere.
2. **No user profiles.** A display name is shown; it leads nowhere.
3. **No replies, threads or mentions.** Comments are a flat list in time order.
4. **No feed and no ranking.** Comments appear only on their dog's profile, oldest first. Nothing lists comments across dogs.
5. **No DMs.** Block stays a client-side mute, not a relationship.
6. **Comments cannot be edited.** An edit would let someone rewrite a comment after it was reported. Deleting your own leaves a tombstone.
7. **Comments are signed-in read, never public**, unlike the dog. A dog is a community identity ([ADR-0012](ADR-0012-public-read-dog-profiles.md)); a person's sentence is not.

Breaking any of these needs a new ADR.

## Trade-offs accepted

- **The filter is a speed bump.** It runs on the device, so a modified client skips it, and anyone determined will get around it with spelling. It is there to stop the obvious; reports and the maintainer do the rest.
- **Block is still a client-side mute**, for the reason ADR-0018 gave: Firestore rules cannot express "not in another user's block list", and a server-side block needs Cloud Functions ([ADR-0004](ADR-0004-firebase-backend.md)).
- **No server-side rate limit.** Rules cap a comment at 500 characters and tie it to the poster's uid; a modified client can still post many. Accepted at pilot scale.
- **Agreement to the rules is kept on the device**, per uid. It is a gate before a first comment, not a legal record, so it needs no server write. A new device shows the rules again.

## Consequences

- **Account deletion removes a person's comments.** Chat kept message text, de-attributed, so other people's conversations had no holes. A comment under a dog has no such neighbours, so deletion now clears the text and the name of every comment the person wrote, including ones they had already deleted. This needs a collection-group read rule on `comments` and the `comments.authorId` index override.
- **Rules and indexes ship together with an app build that has the new deletion code.** Old builds query `messages`, which the new rules no longer allow; a new build against old rules has no `comments` rules at all. The deploy order is the maintainer's.
- **Old chat data is cleared** from Firestore at deploy time. It is not migrated: chat messages were about breeds, not about a particular dog.
- **Someone must read `reports/`.** Apple expects action on a report within 24 hours. That is the maintainer, by hand, via the Admin SDK.

## Reversibility

**Reversible with effort.** The comments section, rules and collection can be removed like chat was. Published comments must be assumed read and copied, so reversal protects only future comments.

**Revisit triggers:** (a) moderation takes more than about an hour a week, or there is any serious safety incident: comments go read-only or are removed; (b) a store rejects the feature: raise moderation to its bar or remove it; (c) comments are used to tell people a dog is safe despite the rules and reports: rethink the surface, since that harm is the one the app exists to avoid ([Principle 2](../../01-product/product-principles.md#2-safety-before-delight)).

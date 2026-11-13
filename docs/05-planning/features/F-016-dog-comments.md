# F-016: Comments on dog profiles

> **Purpose:** Specifies comments on a dog's profile, reporting a dog profile, and the moderation that ships with them. Replaces [F-015](F-015-paw-pack-chats.md).
> **Class:** Living · **Status:** Active (built 2026-11-13 on PR #8; not deployed)
> **Milestone:** [M1](../milestones/M1-registration.md) · **Priority:** P1 · **Complexity:** M · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [ADR-0021](../../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md) · [Security § UGC](../../02-architecture/security.md#user-generated-content-dog-comments) · [Data Model](../../02-architecture/data-model.md#dogsdogidcommentscommentid) · [F-014](F-014-account-management.md) · [App Store runbook](../../06-operations/store-submission/app-store-runbook.md)

## Purpose

Let people leave what they know about a dog on the dog's profile, where the next person who scans it will see it. Replaces the breed chat rooms, which cost more than they returned ([ADR-0021](../../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md)). Meets App Store guideline 1.2 for user-generated content.

## User story

As someone who feeds or meets a neighbourhood dog, I want to leave a short note on its profile, and read what others have left, so that people who care for the same dog know what I know.

## Scope

**In:**

- A "Comments" section at the bottom of the dog profile. Oldest first, 500 characters each, flat list.
- Post (signed in). Delete your own (it reads "Comment deleted."). Press and hold a comment for its actions.
- Report a comment, or the dog profile from the app-bar menu, with one of six reasons.
- Block a person: their comments are hidden from you; they are not told.
- A word filter on the device for slurs and obvious abuse, English and Hindi/Hinglish in both scripts.
- The comment rules, agreed to once per account on each device before a first comment, with a contact email.
- Account deletion clears the text and name of every comment the person wrote.

**Out:** likes, counts, replies, mentions, editing, notifications, a list of comments across dogs, server-side filtering or rate limits ([ADR-0021 invariants](../../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md#invariants-what-keeps-comments-from-becoming-a-feed)).

## Dependencies

- [F-002](F-002-accounts-and-auth.md) for a signed-in user and a display name.
- [F-003](F-003-dog-registration.md) for the dog profile the section sits on.
- [F-014](F-014-account-management.md) for account deletion, whose comments step this feature changes.

## Where it lives

| Part | Code |
|---|---|
| Model, repository, reports | `app/lib/data/comments/` |
| Controller, block filter, rules store, word filter | `app/lib/features/comments/application/` |
| Comments section, rules sheet, report sheet and dog menu | `app/lib/features/comments/presentation/` |
| Rules | `firestore.rules` (`dogs/{dogId}/comments`, `/{path=**}/comments`, `reports`, `users/{uid}/blocks`) |
| Index | `firestore.indexes.json` (`comments.authorId` field override, for account deletion) |
| Tests | `app/test/comments_test.dart`, `app/test/comment_filter_test.dart`, `app/test/account_deletion_test.dart`, `tools/rules_suite.js` |

## Tasks

| ID | Task | Status |
|---|---|---|
| F016-T1 | Data layer: comment model, repository, reports with `targetType`, blocks | Done |
| F016-T2 | Firestore rules and index; rules suite cases; CI job for the rules suite | Done |
| F016-T3 | Account deletion: comments step replaces messages | Done |
| F016-T4 | Comments section on the dog profile; long-press actions | Done |
| F016-T5 | Report-dog menu | Done |
| F016-T6 | Word filter | Done |
| F016-T7 | Comment rules sheet | Done |
| F016-T8 | Remove chat code and tests | Done |
| F016-T9 | Docs (this spec, ADR-0021, data model, security, store docs) | Done |
| F016-T10 | Deploy rules and indexes with a build that has the new deletion code; clear chat data | Open (maintainer) |
| F016-T11 | Check on a phone: section, long-press sheet, rules sheet, report-dog menu | Open (owner) |

## Acceptance criteria

1. A signed-in user can post a comment on any dog; it appears at the end of the list.
2. Before their first comment, they see the rules and must tap Agree; "Not now" posts nothing.
3. A comment with a blocked word is not sent, and the composer says so without repeating the word.
4. Press and hold your own comment: delete. Someone else's: report or block.
5. A blocked person's comments disappear from your view and come back nowhere else on your device.
6. The dog profile menu offers "Report this dog" to signed-in users who did not register the dog.
7. A report confirms only when it was written; a failure says so.
8. Signed-out viewers get no composer and no comment actions. Rules deny them reading comments at all.
9. Deleting an account leaves none of that person's comment text or name.
10. The rules suite passes in CI, including comment and dog-report cases.

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| Comments tell people a street dog is safe | A rule says not to; "Unsafe advice about a dog" is a report reason; revisit trigger (c) in ADR-0021 |
| The filter blocks ordinary words | Whole-word matching; fragments only where no innocent word contains them; words that mean "dog" (kutta) left out; tests list allowed texts |
| Nobody reads reports | The maintainer checks `reports/` daily while the app is in review and live (runbook) |
| Rules deployed before the app build | General deploys rules, indexes and the build together ([ADR-0021](../../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md#consequences)) |

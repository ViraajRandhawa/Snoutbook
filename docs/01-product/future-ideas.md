# Future Ideas

> **Purpose:** The parking lot for every idea outside V1 scope — captured so it stops occupying working memory, explicitly non-binding.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Scope V1](scope-v1.md) · [AI Roadmap](../03-ai/ai-roadmap.md)

**Rules:** Anything may be added; nothing here influences V1 planning. Promotion out of this list requires a scope ADR ([Scope V1 § Changing](scope-v1.md#changing-this-document)). AI/model ideas live in the [AI Roadmap](../03-ai/ai-roadmap.md) instead.

## Product ideas

| Idea | Notes captured |
|---|---|
| Community stewardship of profiles | Multiple caretakers per dog; edit proposals + registrant approval; supersedes registrant-only editing ([ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md) anticipated this) |
| Lost-pet mode | Scan-to-reunite is a natural extension of identity; needs notifications + owner verification — both out of V1 |
| Sighting timeline | "Bruno was last scanned near the park, 3 days ago" — powerful for caretakers; serious privacy design needed (dog location ≈ caretaker location) |
| NGO / ABC-program dashboard | Ear-notch + sterilization field data is genuinely valuable to ABC programs; would need org accounts, exports, data-sharing agreements |
| Vaccination & medical fields | Only with verified vet/NGO roles — unverified medical claims are a safety hazard |
| Feeding coordination | "Who fed Bruno today?" board for caretaker groups — the most-requested community-dog need after identity |
| Adoption flag | "This dog seeks a home" badge + inquiry contact; marketplace mechanics stay out |
| Multi-language UI | Hindi first, then regional languages; content model in the [Breed Knowledge Base](../03-ai/breed-knowledge-base.md) should keep strings localizable |
| Dog "business card" share sheet | Share a profile link/QR outside the app; requires public web profile view |
| Scan streaks / gentle delight | Careful: [Principle 1](product-principles.md#1-identity-not-social) forbids engagement mechanics; anything here must celebrate the dog, not the user |

## Platform & engineering ideas

| Idea | Notes captured |
|---|---|
| Web profile viewer | Read-only dog pages for shared links; also unlocks NGO use |
| Push notifications | Deliberately excluded from V1; first legitimate use is lost-pet mode |
| Offline scan queue | Capture offline, identify when connected; matters in low-connectivity areas |
| Doc tooling in `tools/` | Link checker, index generator, devlog scaffolder — replaces protocol steps with automation once file count justifies it ([Documentation Architecture principle 5](../00-meta/documentation-architecture.md#1-design-principles)) |
| CI pipeline | GitHub Actions: analyze + test both components on push (tracked as TD-001 in [Tech Debt](../07-tracking/tech-debt.md)) |
| Crash reporting (Crashlytics) | Decide at M5; V1 pilot is small enough for manual reports (TD-002) |

## Explicitly rejected (do not revive without new evidence)

| Idea | Why rejected |
|---|---|
| Social feed of dog encounters | Violates [Principle 1](product-principles.md#1-identity-not-social); the product is the dog's identity, not human content |
| Gamified registration incentives (points, leaderboards) | Attracts junk registrations that poison the identity database — quality beats volume for matching |
| "Safety score" per dog | A number invites false confidence; a wrong "safe" rating gets someone bitten ([Principle 2](product-principles.md#2-safety-before-delight)) |

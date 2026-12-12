# ADR-0024: The AI service moves to Modal, and photos go back inline

> **Purpose:** Records where the AI service runs and where photos live after the Google billing account closed, and the owner's no-charge rule that shapes both.
> **Class:** Permanent · **Status:** Accepted · **Supersedes:** [ADR-0013](ADR-0013-cloud-run-hosting.md) (its Cloud Run hosting, for dev)
> **Up:** [ADR Index](README.md) · **Related:** [Data Model](../data-model.md) · [`deploy/modal/DEPLOY.md`](../../../deploy/modal/DEPLOY.md) · TD-BETA-PHOTO in [tech-debt](../../07-tracking/tech-debt.md)

## Context

On 2026-11-16 the billing account behind `pawid-app-dev2` and `pawid-app-prod2` was found closed. Firestore and Auth keep working on the free tier; Cloud Run returned 404/500, and every Cloud Storage call returned 403 ("The billing account for the owning project is disabled in state closed"). The owner wanted a host that isn't Google and is free or cheap. Hugging Face Docker Spaces were tried first and refused with 402: since 2026-07 they need a PRO plan. No card-free host gives the ~2–3 GB the models need.

## Decision

- **The dev AI service runs on Modal** (`viraajrandhawa--snoutbook-ai.modal.run`), built from `ai-service/` unchanged, with the same Firebase-token auth. The owner's rule is that the card on file (there only for the $30/month credit) is never charged and the service may stop instead. So: one container at most (2 cores, 3 GiB), scale to zero after 2 idle minutes, and an hourly `spend_guard` that stops the app at $20 metered or any billed cost, failing closed. The workspace spend limit in Modal's dashboard is a second lock.
- **Photos are stored inline again** (`inlineData`, base64 ≤ 900,000 chars, which the rules already allowed), re-encoded down a quality/size ladder if a photo is too big. The AI service reads the photo doc's `inlineData` before trying the bucket.
- The service reads Firestore as a dedicated service account (`snoutbook-ai-hf@pawid-app-dev2`, `roles/datastore.user` only).

## Consequences

- Firestore's free 1 GiB holds roughly 2,000–4,000 photos. Fine for a beta, but this is not the long-term answer; TD-BETA-PHOTO is open again.
- Photos registered before 2026-11-16 that live in Storage can't be shown or indexed until Storage works again.
- The first scan after an idle spell waits for a cold start (models load, and the index is rebuilt from Firestore).
- Prod has no AI service until the same is done for `pawid-app-prod2`; the prod default URL in `app_env.dart` still points at the dead Cloud Run service.

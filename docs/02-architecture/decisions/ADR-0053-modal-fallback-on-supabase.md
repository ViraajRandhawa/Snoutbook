# ADR-0053: Modal is berry's fallback on Supabase too, photo writes included

> **Purpose:** Records how the app keeps scanning and taking photos when berry doesn't answer, now that the backend is Supabase.
> **Class:** Permanent · **Status:** Accepted · **Amends:** [ADR-0052](ADR-0052-photo-safety.md) (photo writes no longer berry-only), [ADR-0049](ADR-0049-supabase.md) (Supabase builds get the [ADR-0032](ADR-0032-ai-service-on-berry.md) fallback back)
> **Up:** [ADR Index](README.md) · **Related:** [API spec](../api-spec.md) · [Modal deploy](../../../deploy/modal/DEPLOY.md) · `app/lib/core/env/ai_backend_chooser.dart` · `deploy/modal/snoutbook_ai.py`

## Context

Vortex, 2026-12-11 00:05: "use modal as backup or just any sort of service as backup for whenever the pi doesn't respond. We'll lose people like this before they even get on the app." That night berry lost Wi-Fi and rebooted, and `ai.snoutbook.in` answered 502/503 for over ten minutes. A new user gave up adding a dog.

The sb34 audit found that no Supabase build had any fallback. `EnvConfig.resolve` gave Supabase builds no fallback URL because the Modal service still ran `BACKEND=firebase` (it read Firestore and accepted only Firebase tokens). On top of that, ADR-0052 kept every photo route on berry. So while berry was down, every AI request failed: scan, breed, add a dog, photos, profile photo, meets, delete.

## Decision

1. **Modal runs `BACKEND=supabase`**, the same as berry. It uses the same database, storage and token check, plus the explicit-photo filter (`ACTIVE_NSFW`, weights baked into the image). Its secrets come from the `snoutbook-supabase` Modal secret: URL, session-pooler DB URL, service key and APNs key. `serve()` writes them to files because the service reads secrets from files. No background work runs on Modal (no welcome emails, no upkeep, no index listener). The index reloads every `index_ttl_seconds`.
2. **Supabase builds fall back to Modal** (`defaultAiFallbackUrlFor`). The rules of ADR-0032 § (b) are unchanged: the Pi gets a 2 s connect timeout; a connection error, a timeout or any 5xx sends the request to Modal; a down Pi is skipped for 60 s, or for its `Retry-After`.
3. **Photo routes fall back too.** This covers `PUT /v1/dogs/{id}/photos/{id}`, `POST /v1/images/check` and `PUT`/`DELETE /v1/me/avatar`. An upload falls back on a connection error or a 5xx, which is how a missing berry answers. Two cases do not fall back. A timeout (45 s for an upload) goes to the user: it is more often the phone's slow upload than the Pi, and the Pi may still be storing the photo, so two avatar writes could delete each other's file. `UPLOADS_UNAVAILABLE` (the storage cap) also goes to the user, because Modal would give the same answer. Repeating after a 5xx is safe: a dog photo has a fixed path and is upserted, a check is an upsert, and a new avatar replaces the old one. A repeat counts once more toward the daily upload caps. Deletes keep the usual 10 s. The meets keep their only-when-certain rule.
4. **Money.** The rule from `deploy/modal/DEPLOY.md` stays: one container, scale to zero after 2 minutes, and `spend_guard` stops the app at $27 workspace-wide. On top of that, `snoutbook-modal-watch.timer` on berry vpings Vortex once a month when the app is stopped. The ntfy topic never leaves berry.

## Consequences

- Berry down: one Pi attempt, then Modal. Cloudflare answers 502/530 at once when the tunnel or container is gone, so the wait is Modal's cold start (17.8 s measured on 2026-12-11) and the request itself (0.6–5.5 s warm). Later requests within 60 s go straight to Modal.
- A berry that hangs instead of refusing costs 8 s (scan) or 10 s (other) before the request goes to Modal. An upload waits 45 s and then fails; the user's retry goes to Modal if another request has marked berry down by then.
- Cost while berry is down: $0.12 per warm hour. That comes to about $0.005 per burst of use (cold start plus 2 idle minutes) and $2.85 a day at the very worst (warm around the clock).
- Older Supabase builds (3331 and before) have no fallback; only builds from this change on do. Firebase builds get no fallback: Modal would answer their tokens with 401, as berry already does. Firebase has been read-only since the cutover anyway.
- Modal stores dog photos and avatars in the same buckets as berry, so its filter must stay the same model: `ACTIVE_NSFW` in `deploy/modal/snoutbook_ai.py` must match `deploy/berry/compose.yaml`.

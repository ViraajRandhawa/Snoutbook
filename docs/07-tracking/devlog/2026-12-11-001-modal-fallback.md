# 2026-12-11 (001) — Modal is berry's fallback again (sb34)

Vortex, 00:05: "use modal as backup or just any sort of service as backup for whenever the pi doesn't respond. We'll
lose people like this before they even get on the app." Audit, fix, redeploy, verify ([ADR-0053](../../02-architecture/decisions/ADR-0053-modal-fallback-on-supabase.md)).

- **Audit.** No Supabase build had a fallback. `EnvConfig.resolve` gave them no fallback URL because Modal still ran
  `BACKEND=firebase` (it read Firestore and accepted only Firebase tokens). ADR-0052 also kept every photo route on
  the Pi. With berry down, every AI request failed. The user saw Cloudflare's 502/503 as "Couldn’t add X. Check your
  connection and try again." or a scan error.
- **Detection.** Cloudflare answers 502/530 at once when berry is gone, which counts as a 5xx and goes to Modal.
  A berry that hangs costs the 2 s connect timeout or the 8/10 s request timeouts (an upload fails after 45 s). A down Pi is skipped for 60 s.
- **Fix.** Modal now runs `BACKEND=supabase` with a new `snoutbook-supabase` secret and the explicit-photo filter
  baked in. Supabase builds fall back to Modal (Firebase builds don't: Modal takes Supabase tokens only). Photo
  uploads fall back on a connection error or a 5xx; a timeout or the storage cap goes to the user (code review). The register
  error now says to try again in a few minutes and that the photos are kept.
- **Money.** The existing `spend_guard` (stops the app at $27 workspace-wide, hourly) stays. New: a berry user timer,
  `snoutbook-modal-watch`, vpings Vortex once a month when the app is stopped. Cost while berry is down: $0.12 per
  warm hour, about half a cent per burst of use, $2.85 a day at the worst. December to date was $21.44 (subfix $20.30).
- **Deployed** `snoutbook-ai` from this branch (app id `ap-IZL8qs83OseiJHbkpbAUdo`). Verified with a throwaway
  account, one real request per route: healthz (cold 17.8 s), images/check, draft photo PUT, register + index (5.5 s),
  analyze, breed, meets, meets/undo, board/me, avatar PUT and DELETE, photo-index and dog-index DELETE, photo DELETE
  (409, the two-photo minimum: the route answered), dog DELETE, claim (401 for a bogus token). The account, its dog
  and every object were deleted and checked gone.
- **Second backup.** Not built. Hugging Face's free CPU Space (2 vCPU, 16 GB) costs $0, but creating a Docker
  Space answered 402 (paid plan, `deploy/modal/DEPLOY.md`), and a free Space sleeps after 48 h without use, so its
  first request would wait for a full start (not measured). Modal alone covers berry for about 2 days of
  round-the-clock use before the $27 stop, and for weeks of light use.

Not done here: the fallback reaches users only with a new TestFlight build (3331 has none). The watch timer is
installed on berry after merge. Flutter tests ran on CI only (no SDK on berry).

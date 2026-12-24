import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// Receives alerts from outside monitors and stores them in public.ops_alerts through
// ingest_ops_alert, which checks the key against ops_webhook_keys (a hash, never the key).
//   POST /functions/v1/ops-alert?source=sentry|uptime|watch   header x-ops-key: <key>
//   POST /functions/v1/ops-alert?source=bridge[&after=<id>]   the open alerts as JSON, for berry's
//        bridge (deploy/berry/ops-bridge); only a key with can_read, see read_ops_open
// ?key= still works until every caller has moved to the header, but it lands in request
// logs. Deployed with verify_jwt off (config.toml): the key is the only gate.
// First exported from live (version 1, Duet, 2026-12-13) by General on 2026-12-15.
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const MAX_BODY = 512 * 1024; // bytes read from the request (Sentry sends whole events); more is a 413
const MAX_DETAIL = 4000; // characters of JSON stored; more is stored cut
const WATCH_KIND = /^[a-z0-9][a-z0-9:._-]{0,39}$/;
// Kinds the database and the other sources write: a watch can't pose as one of them.
const OWN_KINDS = new Set(["signup", "app_error", "storage", "crash", "uptime", "external", "waitlist"]);

type Obj = Record<string, unknown>;
const isObj = (v: unknown): v is Obj => typeof v === "object" && v !== null && !Array.isArray(v);
// Cut to n UTF-16 units without leaving half of a surrogate pair (jsonb refuses one).
const cut = (s: string, n: number) => (s.length <= n ? s : s.slice(0, n).replace(/[\uD800-\uDBFF]$/, ""));
const trim = (v: unknown, n = 300) => (typeof v === "string" ? cut(v, n) : v);

// The body, or null when it is over MAX_BODY (whatever content-length claims).
async function readBody(req: Request): Promise<string | null> {
  if (req.method !== "POST" || !req.body) return "";
  if (Number(req.headers.get("content-length") ?? "0") > MAX_BODY) return null;
  const reader = req.body.getReader();
  const parts: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > MAX_BODY) {
      await reader.cancel();
      return null;
    }
    parts.push(value);
  }
  const all = new Uint8Array(size);
  let at = 0;
  for (const p of parts) {
    all.set(p, at);
    at += p.length;
  }
  return new TextDecoder().decode(all);
}

// The detail as stored: NUL removed from every string (jsonb refuses \u0000); one too long
// to store whole keeps its short routing fields and the first characters of the rest.
function capped(detail: Obj): Obj {
  const s = JSON.stringify(detail, (_k, v) => (typeof v === "string" ? v.replaceAll("\u0000", "") : v));
  if (s.length <= MAX_DETAIL) return JSON.parse(s);
  const keep: Obj = {};
  for (const k of ["source", "severity", "status", "title", "monitor", "alert"]) {
    const v = detail[k];
    if (typeof v === "string") keep[k] = cut(v.replaceAll("\u0000", ""), 200);
    else if (typeof v === "number" || typeof v === "boolean") keep[k] = v;
  }
  return { ...keep, truncated: cut(s, MAX_DETAIL - 1500) };
}

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const key = req.headers.get("x-ops-key") ?? url.searchParams.get("key") ?? "";
  if (!key) return new Response("forbidden", { status: 403 });
  const source = (url.searchParams.get("source") ?? "external").slice(0, 20);

  if (source === "bridge") {
    const after = url.searchParams.get("after") ?? "";
    const { data, error } = await db.rpc("read_ops_open", {
      p_key: req.headers.get("x-ops-key") ?? "", // the header only: a query lands in request logs
      p_after: /^\d{1,15}$/.test(after) ? Number(after) : null,
    });
    if (error) {
      console.error("read_ops_open failed", error.code, error.message);
      return new Response("error", { status: 500 });
    }
    return data === null ? new Response("forbidden", { status: 403 }) : Response.json(data);
  }

  const text = await readBody(req);
  if (text === null) return new Response("too large", { status: 413 });
  let body: Obj = {};
  if (text) {
    try {
      const j = JSON.parse(text);
      body = isObj(j) ? j : { value: j };
    } catch {
      body = Object.fromEntries(new URLSearchParams(text));
    }
  }
  // UptimeRobot can also send values as query parameters.
  for (const [k, v] of url.searchParams) if (k !== "key" && k !== "source" && body[k] === undefined) body[k] = v;

  // deno-lint-ignore no-explicit-any
  const b = body as any;
  let kind: string;
  let detail: Obj;
  if (source === "sentry") {
    const d = b.data ?? {};
    const issue = d.issue ?? d.event ?? d.error ?? {};
    kind = "crash";
    detail = {
      source,
      action: b.action ?? req.headers.get("sentry-hook-resource"),
      title: trim(issue.title ?? issue.message ?? b.message),
      culprit: trim(issue.culprit),
      level: issue.level ?? b.level,
      url: issue.web_url ?? issue.permalink ?? b.url,
      project: b.project_name ?? b.project,
    };
  } else if (source === "uptime") {
    kind = "uptime";
    detail = {
      source,
      monitor: trim(b.monitorFriendlyName ?? b.monitor_name ?? b.monitorURL),
      url: trim(b.monitorURL),
      alert: b.alertTypeFriendlyName ?? b.alertType,
      reason: trim(b.alertDetails),
      duration_s: b.alertDuration,
    };
  } else if (source === "watch") {
    // berry's and GitHub's watch (#183): kind is the check's fingerprint (down:site,
    // tls:<host>, gh:<workflow>), detail carries severity, status, title, run and the rest.
    kind = typeof b.kind === "string" && WATCH_KIND.test(b.kind) && !OWN_KINDS.has(b.kind) ? b.kind : "watch";
    const base: Obj = isObj(b.detail) ? b.detail : b.detail === undefined ? {} : { value: b.detail };
    for (const k of ["severity", "status", "title", "run"]) if (base[k] === undefined && b[k] !== undefined) base[k] = b[k];
    detail = { ...base, source };
  } else {
    kind = "external";
    detail = { source, body };
  }

  const { data, error } = await db.rpc("ingest_ops_alert", { p_key: key, p_kind: kind, p_detail: capped(detail) });
  if (error) {
    console.error("ingest_ops_alert failed", error.code, error.message);
    return new Response("error", { status: 500 });
  }
  if (data !== true) return new Response("forbidden", { status: 403 });
  return new Response("ok", { status: 200 });
});

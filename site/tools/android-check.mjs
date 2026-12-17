// Checks /android on a narrow phone, the way Instagram's in-app browser opens it, with Supabase
// stubbed (no request leaves the machine). Serve site/ first, then:
//   python3 -m http.server 8741 --bind 127.0.0.1 &   (from site/)
//   node tools/android-check.mjs <chrome-headless-shell> <out-dir>
// Writes android-*.png to out-dir and exits 1 if a check fails. Needs Node 22+ (global WebSocket).
import { spawn } from "node:child_process";
import { writeFileSync } from "node:fs";

const [chrome, out] = process.argv.slice(2);
const PAGE = "http://127.0.0.1:8741/android.html?src=ig&utm_medium=social"; // http.server has no cleanUrls
const PORT = 9241;
const W = 390, H = 844;
const UA = "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) " +
  "Version/4.0 Chrome/131.0.0.0 Mobile Safari/537.36 Instagram 360.0.0.0.0 Android";

const proc = spawn(chrome, ["--no-sandbox", "--hide-scrollbars", "--force-prefers-reduced-motion",
  `--remote-debugging-port=${PORT}`, "about:blank"], { stdio: "ignore" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let fails = 0;
const check = (ok, what) => { console.log(`${ok ? "ok" : "FAIL"} - ${what}`); if (!ok) fails++; };

let target;
for (let i = 0; i < 50 && !target; i++) {
  try { target = (await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json()).find((t) => t.type === "page"); }
  catch { await sleep(200); }
}
const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener("open", r));
let id = 0; const waiting = new Map(); const handlers = [];
ws.addEventListener("message", (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id && waiting.has(m.id)) { waiting.get(m.id)(m); waiting.delete(m.id); }
  else handlers.forEach((h) => h(m));
});
const send = (method, params = {}) => new Promise((res, rej) => {
  const n = ++id; waiting.set(n, (m) => (m.error ? rej(new Error(method + ": " + m.error.message)) : res(m.result)));
  ws.send(JSON.stringify({ id: n, method, params }));
});
const js = async (expr) => (await send("Runtime.evaluate", { expression: expr, awaitPromise: true, returnByValue: true })).result.value;

// The stub: answers each RPC with `reply` (or fails the request when reply is null).
let reply = '"joined"'; const calls = [];
const CORS = [{ name: "Access-Control-Allow-Origin", value: "*" }, { name: "Content-Type", value: "application/json" }];
handlers.push(async (m) => {
  if (m.method !== "Fetch.requestPaused") return;
  const r = m.params.request;
  if (r.method === "OPTIONS") {
    return send("Fetch.fulfillRequest", { requestId: m.params.requestId, responseCode: 204, responseHeaders: [...CORS,
      { name: "Access-Control-Allow-Headers", value: "apikey, content-type" }, { name: "Access-Control-Allow-Methods", value: "POST" }] });
  }
  calls.push({ url: r.url, body: JSON.parse(r.postData || "{}"), apikey: r.headers.apikey });
  if (reply === null) return send("Fetch.failRequest", { requestId: m.params.requestId, errorReason: "InternetDisconnected" });
  return send("Fetch.fulfillRequest", { requestId: m.params.requestId, responseCode: 200, responseHeaders: CORS,
    body: Buffer.from(reply).toString("base64") });
});

await send("Page.enable"); await send("Runtime.enable");
await send("Fetch.enable", { patterns: [{ urlPattern: "*supabase.co/*" }] });
await send("Emulation.setDeviceMetricsOverride", { width: W, height: H, deviceScaleFactor: 2, mobile: true });
await send("Emulation.setUserAgentOverride", { userAgent: UA });
await send("Emulation.setTouchEmulationEnabled", { enabled: true });

async function shot(name, full) {
  const params = { format: "png" };
  if (full) {
    const h = await js("document.documentElement.scrollHeight");
    params.captureBeyondViewport = true; params.clip = { x: 0, y: 0, width: W, height: h, scale: 1 };
  }
  writeFileSync(`${out}/android-${name}.png`, Buffer.from((await send("Page.captureScreenshot", params)).data, "base64"));
}
async function load(scheme) {
  await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: scheme }] });
  await send("Page.navigate", { url: PAGE });
  for (let i = 0; i < 50 && (await js("document.readyState")) !== "complete"; i++) await sleep(100);
  await js("document.fonts.ready.then(() => true)");
}
const status = (sel) => js(`document.querySelector('${sel}').textContent`);
const fill = (sel, v) => js(`(() => { const e = document.querySelector('${sel}'); e.value = ${JSON.stringify(v)}; return true; })()`);
const tick = (sel) => js(`(() => { document.querySelector('${sel}').checked = true; return true; })()`);
const submit = async (sel) => { await js(`document.querySelector('${sel}').click()`); await sleep(400); };

await load("light");
await shot("light-full", true);
await shot("light-top", false);
check(await js(`document.documentElement.scrollWidth <= ${W}`), "no sideways scroll at 390 px");
check(await js("getComputedStyle(document.getElementById('email')).fontSize") === "17px", "email field is 17px (no zoom on focus)");
check(await js("document.getElementById('website').getBoundingClientRect().left < 0"), "the honeypot is off screen");
check(await js("document.getElementById('join-go').getBoundingClientRect().height >= 44"), "the button is at least 44 px tall");

await fill("#email", "not-an-email"); await tick("#adult"); await tick("#consent"); await submit("#join-go");
check(calls.length === 0 && /doesn’t look right/.test(await status("#join-status")), "a bad email is caught on the page");
await fill("#email", " Someone@Gmail.com "); await js("document.getElementById('consent').checked = false"); await submit("#join-go");
check(calls.length === 0 && /both boxes/.test(await status("#join-status")), "an unticked box is caught on the page");

await tick("#consent"); await submit("#join-go");
const c = calls.at(-1) || { body: {} };
check(c.url?.endsWith("/rest/v1/rpc/join_android_waitlist") && c.apikey?.startsWith("sb_publishable_"), "join calls the RPC with the publishable key");
check(c.body.p_email === "Someone@Gmail.com" && c.body.p_adult === true && c.body.p_consent === true &&
  c.body.p_source === "ig" && c.body.p_website === "", "join sends the email, both boxes, source ig, an empty honeypot");
check(/on the list.*Someone@Gmail\.com/.test(await status("#join-status")), "joined: says so, with the email");
check(await js("document.getElementById('email').value === '' && !document.getElementById('adult').checked"), "joined: the form is cleared");
await js("document.getElementById('join').scrollIntoView()"); await sleep(100);
await shot("joined", false);

reply = '"already"'; await fill("#email", "someone@gmail.com"); await tick("#adult"); await tick("#consent"); await submit("#join-go");
check((await status("#join-status")) === "You’re already on the list.", "already: says only that");
await shot("already", false);
reply = '"busy"'; await submit("#join-go");
check(/try again/.test(await status("#join-status")), "busy: asks to try later");
reply = null; await submit("#join-go");
check(/couldn’t reach/.test(await status("#join-status")), "offline: says so");
check(await js("!document.getElementById('join-go').disabled"), "the button works again after a failure");

reply = '"removed"'; await fill("#leave-email", "someone@gmail.com"); await submit("#leave-go");
check(calls.at(-1).url.endsWith("/leave_android_waitlist") && /If that email was on the list/.test(await status("#leave-status")),
  "remove: one answer whether or not it was there");
await js("document.getElementById('leave').scrollIntoView()"); await sleep(100);
await shot("removed", false);

await load("dark");
await shot("dark-top", false);

ws.close(); proc.kill();
console.log(fails ? `${fails} failed` : "all passed");
process.exit(fails ? 1 : 0);

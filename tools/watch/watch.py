#!/usr/bin/env python3
"""Snoutbook's outside watch (sb41, 2026-12-15), run by .github/workflows/watch.yml.

It checks, from GitHub's runners, what berry can't check about itself, and sends what it finds to
Supabase's `ops-alert` edge function (`?source=watch`, key in the `x-ops-key` header), which stores it in
`ops_alerts`. Without OPS_ALERT_KEY it only
prints what it would send, and stays green.

  watch.py probe         every 15 min: the website, the AI on berry (public URL), Supabase REST and auth.
                         One heartbeat carries every check, keyed by the alert it would raise; the
                         database (ops_alerts' dedupe trigger, 20261215120000_ops_watch.sql) clears the
                         open alert of each check that passes.
  watch.py daily         TLS days left, domain expiry (RDAP), the Modal fallback, and a heartbeat like the
                         probe's. Modal is probed once a day because every probe starts a container
                         that Modal bills.
  watch.py workflow-run  a workflow finished on main: a failure raises gh:<name>; a success right after a
                         failure sends status resolved, which the same trigger turns into clearing it.
  watch.py deployment    a Vercel production deployment failed (raise) or succeeded (clear).

Each alert is kind = fingerprint (40 chars at most) and detail = {severity, status, title, ...}. Detail
holds counts, codes and URLs only: never names, emails or keys. An urgent problem also turns the run red,
so GitHub emails the owner even when berry, which pushes to the phone, is down.
"""
from __future__ import annotations

import datetime as dt
import json
import os
import re
import socket
import ssl
import sys
import time
import urllib.error
import urllib.request

E = os.environ.get
SITE = 'https://snoutbook.in/'
AI = 'https://ai.snoutbook.in/v1/healthz'
MODAL = 'https://viraajrandhawa--snoutbook-ai.us-east.modal.run/v1/healthz'
TLS_HOSTS = ('snoutbook.in', 'www.snoutbook.in', 'ai.snoutbook.in')
DOMAIN = 'snoutbook.in'
FAILED = ('failure', 'timed_out', 'startup_failure')
UA = {'User-Agent': 'snoutbook-watch'}
problems: list[str] = []   # urgent alerts and failed sends: the run ends red when any


def http(url, headers=None, timeout=20, data=None):
    """(status or 0, milliseconds, body head). Redirects are followed."""
    req = urllib.request.Request(url, data=data, headers={**UA, **(headers or {})})
    t = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            code, body = r.status, r.read(200_000)   # an RDAP answer is ~5-20 KB
    except urllib.error.HTTPError as e:
        code, body = e.code, b''
    except (urllib.error.URLError, OSError):
        code, body = 0, b''
    return code, int((time.monotonic() - t) * 1000), body


def send(kind, severity, title, status='open', **detail):
    kind = kind[:40]
    print(f'{status:8} {severity:6} {kind}: {title}')
    if severity == 'urgent' and status == 'open':
        problems.append(kind)
    key, base = E('OPS_ALERT_KEY'), E('SUPABASE_URL')
    if not key or not base:
        return
    body = json.dumps({'kind': kind, 'detail': {'severity': severity, 'status': status, 'title': title,
                                                'run': E('RUN_URL', ''), **detail}}).encode()
    code, _, _ = http(f'{base.rstrip("/")}/functions/v1/ops-alert?source=watch',
                      {'Content-Type': 'application/json', 'x-ops-key': key}, data=body)
    if not 200 <= code < 300:
        print(f'::error::ops-alert answered {code} for {kind}')
        problems.append(f'send:{kind}')


def check(url, ok, headers=None, tries=3, wait=20, timeout=20):
    """Probe up to `tries` times (runners' networks blip); the last result counts."""
    for i in range(tries):
        code, ms, _ = http(url, headers, timeout)
        if ok(code):
            break
        if i < tries - 1:
            time.sleep(wait)
    return {'ok': ok(code), 'code': code, 'ms': ms}


def probe(wait=20):
    results = {'site': check(SITE, lambda c: c == 200, wait=wait),
               # 503 = berry is shedding load: berry raises that itself (snoutbook:ai-shed).
               'ai': check(AI, lambda c: c in (200, 503), wait=wait)}
    anon, base = E('SUPABASE_ANON_KEY'), (E('SUPABASE_URL') or '').rstrip('/')
    if anon and base:
        h = {'apikey': anon}
        # PostgREST answers 503 when it can't reach Postgres; anything below 500 means the DB is there.
        results['db'] = check(f'{base}/rest/v1/', lambda c: 0 < c < 500, h, wait=wait)
        results['auth'] = check(f'{base}/auth/v1/health', lambda c: c == 200, h, wait=wait)
    titles = {'site': ('urgent', 'snoutbook.in is down'),
              'ai': ('high', 'The AI on berry cannot be reached from the internet (the app falls back to Modal)'),
              'db': ('urgent', 'Supabase database is not answering'),
              'auth': ('urgent', 'Supabase sign-in (auth) is not answering')}
    for name, r in results.items():
        if not r['ok']:
            sev, title = titles[name]
            send(f'down:{name}', sev, title, code=r['code'], ms=r['ms'])
    send('heartbeat:github', 'info', 'outside watch ran', status='ok',
         checks={f'down:{name}': r for name, r in results.items()})


def tls_days(host, now=None):
    ctx = ssl.create_default_context()
    with socket.create_connection((host, 443), timeout=15) as s, ctx.wrap_socket(s, server_hostname=host) as t:
        end = ssl.cert_time_to_seconds(t.getpeercert()['notAfter'])
    return int((end - (now or time.time())) // 86400)


def rdap_days(data, now=None):
    """Days to the 'expiration' event of an RDAP domain answer, or None."""
    for ev in data.get('events', []):
        if ev.get('eventAction') == 'expiration':
            end = dt.datetime.fromisoformat(ev['eventDate'].replace('Z', '+00:00'))
            return int((end.timestamp() - (now or time.time())) // 86400)
    return None


def expiry(kind, what, days, high, urgent):
    if days is None or days < urgent:
        send(kind, 'urgent', f'{what} expires in {days} days' if days is not None else f'{what}: expiry unknown',
             days=days)
    elif days < high:
        send(kind, 'high', f'{what} expires in {days} days', days=days)
    return {'ok': days is not None and days >= high, 'days': days}


def daily():
    out = {}
    for host in TLS_HOSTS:
        try:
            days = tls_days(host)
        except (OSError, ssl.SSLError, KeyError, ValueError) as e:
            days = None
            print(f'TLS {host}: {type(e).__name__}')
        out[f'tls:{host}'] = expiry(f'tls:{host}', f'The TLS certificate of {host}', days, 14, 7)
    for i in range(2):   # rdap.org redirects to the registry, which blips now and then
        code, _, body = http(f'https://rdap.org/domain/{DOMAIN}', timeout=30)
        if code == 200 or i:
            break
        time.sleep(15)
    try:
        days = rdap_days(json.loads(body)) if code == 200 else None
    except ValueError:
        days = None
    out['rdap:' + DOMAIN] = {'ok': days is not None, 'code': code}
    if days is None:
        send('rdap:' + DOMAIN, 'high', f'Could not read when {DOMAIN} expires (RDAP {code})', code=code)
    else:
        out['domain:' + DOMAIN] = expiry('domain:' + DOMAIN, f'The domain {DOMAIN}', days, 30, 7)
    m = check(MODAL, lambda c: c == 200, tries=2, wait=30, timeout=90)   # a cold start takes a while
    if not m['ok']:
        send('down:modal', 'high', 'The Modal fallback for the AI is not answering', code=m['code'])
    out['down:modal'] = m
    send('heartbeat:github-daily', 'info', 'outside daily watch ran', status='ok', checks=out)


def slug(name):
    return re.sub(r'[^a-z0-9]+', '-', name.lower()).strip('-')


def previous_conclusion(run, gh=None):
    """Conclusion before `run`: its own earlier attempt after a re-run (same id and
    run_number), else the previous run of the workflow on main from this repo, or None."""
    repo, token = E('GITHUB_REPOSITORY'), E('GH_TOKEN')
    if gh is None:
        def gh(path):
            code, _, body = http(f'https://api.github.com/repos/{repo}/{path}',
                                 {'Authorization': f'Bearer {token}', 'Accept': 'application/vnd.github+json'})
            return json.loads(body) if code == 200 else {}
    attempt = run.get('run_attempt') or 1
    if attempt > 1:
        return gh(f'actions/runs/{run["id"]}/attempts/{attempt - 1}').get('conclusion')
    runs = gh(f'actions/workflows/{run["workflow_id"]}/runs?branch=main&status=completed&per_page=5')
    mine = run['head_repository']['full_name']
    older = [r for r in runs.get('workflow_runs', []) if r['id'] != run['id'] and r['run_number'] < run['run_number']
             and (r.get('head_repository') or {}).get('full_name') == mine]   # not a fork's branch called main
    return older[0]['conclusion'] if older else None


def workflow_run(event, gh=None):
    run = event['workflow_run']
    if run['head_repository']['full_name'] != event['repository']['full_name'] or run['head_branch'] != 'main':
        return   # a fork's branch called main, or another branch
    kind, name = 'gh:' + slug(run['name']), run['name']
    if run['conclusion'] in FAILED:
        send(kind, 'high', f'GitHub workflow "{name}" failed on main', url=run['html_url'], run_no=run['run_number'])
    elif run['conclusion'] == 'success' and previous_conclusion(run, gh) in FAILED:
        send(kind, 'info', f'GitHub workflow "{name}" passes on main again', status='resolved', url=run['html_url'])


def deployment(event):
    d, st = event['deployment'], event['deployment_status']
    env = (d.get('environment') or '').lower()
    if not d.get('creator', {}).get('login', '').startswith('vercel') or not env.startswith('production'):
        return   # previews, and GitHub's own environments (their workflow_run covers them)
    if st['state'] in ('failure', 'error'):
        send('deploy:vercel', 'high', 'The website deploy on Vercel failed', url=st.get('target_url') or '')
    elif st['state'] == 'success':
        send('deploy:vercel', 'info', 'The website deploy on Vercel works again', status='resolved')


def main(argv):
    mode = argv[1] if len(argv) > 1 else 'probe'
    if mode in ('workflow-run', 'deployment'):
        with open(E('GITHUB_EVENT_PATH')) as f:
            event = json.load(f)
        (workflow_run if mode == 'workflow-run' else deployment)(event)
    elif mode in ('probe', 'daily'):
        (probe if mode == 'probe' else daily)()
    else:
        sys.exit(f'unknown mode {mode}')
    if not (E('OPS_ALERT_KEY') and E('SUPABASE_URL')):
        print('OPS_ALERT_KEY or SUPABASE_URL is not set: nothing was sent')
    if problems:
        print(f'::error::needs attention: {", ".join(problems)}')
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))

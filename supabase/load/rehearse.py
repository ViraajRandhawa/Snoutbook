"""Times every read of the app and every query of the AI service and the jobs on the seeded
database, as the role that makes it. Writes are rolled back. Prints one table and the plans
of what is slow. CI's throwaway database only."""

import json
import os
import statistics
import sys

import psycopg

DSN = os.environ["LOAD_DSN"]
SLOW_MS = 50.0


def u(i: int) -> str:
    return f"00000000-0000-4000-8000-{i:012x}"


DOG = (
    "id, name, status, sex, age_band, ear_notch, collar, temperament_tags, notes, area_label, city,"
    " home_source, place_source, approx_geohash, kind, photo_base64, nose_print_status, primary_photo_id,"
    " key_photo_crop, registered_by, created_at, breed_label, breed_estimate, archived_at"
)
META = "id, status, archived_at, approx_geohash, breed_label, breed_estimate, kind, registered_by::text"
PIN = "dog_id, cell, kind, name, thumb, seen_at"
SCORE = "uid, points, met, added, week_key, week_points, week_met, week_added, name"
IDS = ",".join(f"'dog{i}'" for i in range(1, 301))
A, S = "authenticated", "service"

# name, role, user, sql
READS = [
    ("map, one neighbourhood", A, 5000, f"select {PIN} from map_pins where cell >= 'ttnf7' and cell < 'ttnf7{{' limit 200"),
    ("map, a city", A, 5000, f"select {PIN} from map_pins where cell >= 'ttnf' and cell < 'ttnf{{' limit 200"),
    ("map, a city, signed out", "anon", None, f"select {PIN} from map_pins where cell >= 'ttnf' and cell < 'ttnf{{' limit 200"),
    ("map, the country", A, 5000, f"select {PIN} from map_pins where cell >= 't' and cell < 't{{' limit 200"),
    ("area's dogs for a scan, page 1", A, 5000, f"select {PIN} from map_pins where cell >= 'ttnf' and cell < 'ttnf{{' order by cell, dog_id limit 200"),
    ("area's dogs for a scan, page 5", A, 5000, f"select {PIN} from map_pins where cell >= 'ttnf' and cell < 'ttnf{{' order by cell, dog_id limit 200 offset 800"),
    ("one dog", A, 5000, f"select {DOG} from dogs where id = 'dog777'"),
    ("a dog's photos", A, 5000, "select id, type, uploaded_by, storage_path, created_at, crop from dog_photos where dog_id = 'dog777' order by created_at, id"),
    ("a dog's photos, signed out", "anon", None, "select id, type, uploaded_by, storage_path, created_at, crop from dog_photos where dog_id = 'dog777' order by created_at, id"),
    ("a dog's comments", A, 5000, "select id, body, author_id, author_name, created_at from comments where dog_id = 'dog777' order by created_at, id"),
    ("2,000 comments on one dog", A, 5000, "select id, body, author_id, author_name, created_at from comments where dog_id = 'dog1' order by created_at, id"),
    ("my dogs, two", A, 5000, f"select {DOG} from dogs where registered_by = '{u(5000)}' and status = 'active' order by created_at desc limit 500"),
    ("my dogs, 500", A, 1, f"select {DOG} from dogs where registered_by = '{u(1)}' and status = 'active' order by created_at desc limit 500"),
    ("newest 200 dogs (AI matching)", A, 5000, f"select {DOG} from dogs where status = 'active' order by created_at desc limit 200"),
    ("my score", A, 5000, f"select {SCORE}, had_hidden_name from scores where uid = '{u(5000)}'"),
    ("board, week", A, 5000, f"select {SCORE} from scores where week_points > 0 and week_key = '2026-W52' order by week_points desc limit 50"),
    ("board, all time", A, 5000, f"select {SCORE} from scores where points > 0 order by points desc limit 50"),
    ("board, all time, met", A, 5000, f"select {SCORE} from scores where met > 0 order by met desc limit 50"),
    ("board, signed out", "anon", None, f"select {SCORE} from scores where points > 0 order by points desc limit 50"),
    ("dog board, week", A, 5000, "select dog_id, scans, week_key, week_scans, name from dog_scores where week_key = '2026-W52' order by week_scans desc limit 50"),
    ("dog board, signed out", "anon", None, "select dog_id, scans, week_key, week_scans, name from dog_scores order by scans desc limit 50"),
    ("dog board, 300 nearby", A, 5000, f"select dog_id, scans, week_key, week_scans, name from dog_scores where dog_id in ({IDS})"),
    ("dogs I met, 3,000", A, 2, f"select dog_id, at from meets where uid = '{u(2)}' order by at desc limit 300"),
    ("sightings to review", A, 1, "select scan_id, dog_id, answer, status, created_at from scan_confirmations where status = 'pending' order by created_at limit 50"),
    ("AI: the day's scans", S, None, f"select count(*) from scan_receipts where uid = '{u(5000)}'::uuid and created_at > now() - interval '24 hours'"),
    ("AI start: dogs", S, None, f"select {META} from dogs"),
    ("AI start: vectors", S, None, "select id, dog_id, embedding from dog_photos where embedding_model_id = 'm' and embedding is not null and not exists (select 1 from photo_holds h where h.photo_id = dog_photos.id)"),
    ("AI start: log", S, None, "select coalesce(max(seq), 0), coalesce(array_agg(seq) filter (where at > now() - make_interval(secs => 600)), '{}') from change_log"),
    ("AI poll: changes", S, None, "select seq, tbl, id, dog_id from change_log where seq > 59990 order by seq"),
    ("AI poll: pets on the map", S, None, "select dog_id from map_pins where kind = 'pet'"),
    ("push: who is near", S, None, "select d.user_id::text, c.token from push_cells c join push_devices d using (token) where c.kind = 'nearNew' and c.cell = 'ttnf7' and d.platform = 'ios' order by 1, 2"),
    ("push: queue", S, None, "select id, kind, user_id::text, dog_id, payload, attempts from push_queue where sent_at is null and attempts < 3 and not_before <= now() order by kind = any('{checkIn,weeklyRecap}'), id limit 1000"),
    ("upload: storage used", S, None, "select public.storage_bytes_used()"),
    ("upkeep: loose photos", S, None, "select o.bucket_id, o.name from storage.objects o where o.bucket_id in ('dog-photos', 'dog-photos-held') and o.created_at < now() - interval '24 hours' and not exists (select 1 from dog_photos p where p.storage_path = o.name) and o.name not like 'avatars/%' order by o.created_at limit 200"),
    ("upkeep: deleted dogs", S, None, "select o.name from storage.objects o join dogs d on d.id = split_part(o.name, '/', 1) where o.bucket_id = 'dog-photos' and d.status = 'deleted' order by o.created_at limit 200"),
    ("upkeep: open reports", S, None, "select r.id from reports r where r.created_at > now() - interval '3 days' and r.handled_at is null and not exists (select 1 from report_alerts a where a.report_id = r.id) order by r.created_at limit 200"),
    ("upkeep: missing welcome", S, None, "select count(*) from auth.users u where welcome_eligible(u) and (u.banned_until is null or u.banned_until < now()) and not exists (select 1 from welcome_emails w where w.user_id = u.id)"),
]
WRITES = [
    ("comment on a dog", A, 5000, "insert into comments (dog_id, body, author_name) values ('dog777', 'Hello', 'User')"),
    ("comment on the busiest dog", A, 5000, "insert into comments (dog_id, body, author_name) values ('dog1', 'Hello', 'User')"),
    ("rename a dog", A, 5000, f"update dogs set name = 'New' where id = (select id from dogs where registered_by = '{u(5000)}' limit 1)"),
    ("report an error", A, 5000, "select log_app_error('Error', 'message', 'stack', 'flutter', '1.0', 'ios')"),
    ("a meet", S, None, f"select board_record_meet('{u(5000)}', 'dog19999', '{u(9)}')"),
    ("a scan's receipt", S, None, f"select write_scan_receipt('new', '{{\"uid\": \"{u(5000)}\", \"rows\": {{}}, \"mode\": \"area\"}}', 24)"),
    ("delete a dog", S, None, "select erase_dog('dog777', false)"),
    ("delete the busiest dog", S, None, "select erase_dog('dog1', false)"),
    ("delete an account", A, 5000, "select delete_my_account()"),
    ("delete the account with 500 dogs", A, 1, "select delete_my_account()"),
    ("job: confirmations, 4 a day", S, None, "select job_expire_confirmations()"),
    ("job: daily sweep", S, None, "select job_daily_sweep()"),
    ("job: Monday recap", S, None, "select job_monday_recap()"),
    ("job: weekly check-ins", S, None, "select job_weekly_checkins()"),
    ("job: change log, hourly", S, None, "select job_prune_change_log()"),
    ("job: old errors", S, None, "select job_purge_app_errors()"),
    ("job: ops watch, every 5 min", S, None, "select ops_watch()"),
    ("job: size watch, hourly", S, None, "select ops_watch_size()"),
]


def scans(node: dict, out: list[str]) -> list[str]:
    if node["Node Type"] == "Seq Scan" and node["Actual Rows"] + node.get("Rows Removed by Filter", 0) > 5000:
        out.append(node["Relation Name"])
    for child in node.get("Plans", []):
        scans(child, out)
    return out


def main() -> None:
    rows: list[str] = []
    notes: list[str] = []
    slow: list[str] = []
    with psycopg.connect(DSN, autocommit=True) as conn:
        conn.add_notice_handler(lambda d: notes.append(d.message_primary or ""))
        conn.execute("load 'auto_explain'")
        for s in ("log_nested_statements = on", "log_analyze = on", "log_min_duration = 30", "log_timing = off"):
            conn.execute(f"set auto_explain.{s}")
        conn.execute("set statement_timeout = '60s'")
        for kind, (name, role, user, sql) in [("read", q) for q in READS] + [("write", q) for q in WRITES]:
            times, plan, notes[:] = [], {}, []
            try:
                for turn in range(3 if kind == "read" else 1):
                    with conn.transaction(force_rollback=True):
                        if kind == "write":
                            conn.execute("set local client_min_messages = log")
                        if role != S:
                            claims = {"role": role, **({"sub": u(user)} if user else {})}
                            conn.execute("select set_config('request.jwt.claims', %s, true)", (json.dumps(claims),))
                            conn.execute(f"set local role {role}")
                        opts = "analyze, serialize text, format json" if kind == "read" else "analyze, format json"
                        plan = conn.execute(f"explain ({opts}) {sql}").fetchone()[0][0]
                        size = plan.get("Serialization", {}).get("Output Volume", 0)
                        took = plan["Execution Time"] + plan["Planning Time"]
                        times.append(took)
            except psycopg.Error as e:
                rows.append(f"| {name} | FAILED: {str(e).splitlines()[0][:120]} | | | |")
                continue
            ms = statistics.median(times)
            seq = ", ".join(sorted(set(scans(plan["Plan"], []))))
            rows.append(f"| {name} | {ms:.1f} | {plan['Plan']['Actual Rows']:.0f} | {size} | {seq} |")
            if ms > SLOW_MS:
                text = "\n".join(n[:2500] for n in notes if "duration" in n) if kind == "write" else json.dumps(plan["Plan"])[:2500]
                slow.append(f"### {name}: {ms:.0f} ms\n{text}")
        sizes = conn.execute(
            "select relname, pg_total_relation_size(c.oid) / 1000000, reltuples::bigint from pg_class c"
            " join pg_namespace n on n.oid = relnamespace where relkind = 'r' and nspname in ('public', 'auth', 'storage')"
            " order by 2 desc limit 12"
        ).fetchall()
        total = conn.execute("select pg_database_size(current_database()) / 1000000").fetchone()[0]
    print("| What | ms | rows | KB | reads the whole of |\n|---|---|---|---|---|")
    print("\n".join(rows))
    print(f"\n| table | MB | rows |\n|---|---|---|\n| all | {total} | |")
    print("\n".join(f"| {t} | {mb} | {n} |" for t, mb, n in sizes))
    print("\n".join(slow), file=sys.stderr)


main()

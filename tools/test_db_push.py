"""Tests for tools/db_push.py. Run: python -m pytest -q tools/test_db_push.py"""
import importlib.util
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

spec = importlib.util.spec_from_file_location("db_push", Path(__file__).with_name("db_push.py"))
db_push = importlib.util.module_from_spec(spec)
spec.loader.exec_module(db_push)


def files(tmp_path, *names):
    for n in names:
        (tmp_path / f"{n}.sql").write_text("select 1;\n")
    return db_push.local_migrations(tmp_path)


def test_matches_by_name_not_version(tmp_path):
    local = files(tmp_path, "20261209000100_core", "20261211101200_photo_rules", "20261212000100_usernames")
    live = [("20261209000100", "core"), ("20261212154036", "photo_rules")]
    pending, unknown, ooo = db_push.plan(local, live)
    assert [n for _, n, _ in pending] == ["usernames"]
    assert unknown == [] and ooo == []


def test_alias_counts_as_applied(tmp_path):
    local = files(tmp_path, "20261210000100_map_pins_cell_collation")
    pending, unknown, _ = db_push.plan(local, [("20261210022920", "map_pins_cell_c_collation")])
    assert pending == [] and unknown == []
    # the local stack records the file's own name
    pending, unknown, _ = db_push.plan(local, [("20261210000100", "map_pins_cell_collation")])
    assert pending == [] and unknown == []


def test_live_name_missing_here_is_reported(tmp_path):
    local = files(tmp_path, "20261209000100_core")
    _, unknown, _ = db_push.plan(local, [("1", "core"), ("2", "newer_thing")])
    assert unknown == ["newer_thing"]


def test_out_of_order_is_flagged(tmp_path):
    local = files(tmp_path, "20261211000100_early", "20261211000200_late")
    pending, _, ooo = db_push.plan(local, [("x", "late")])
    assert [n for _, n, _ in pending] == ["early"]
    assert [n for _, n, _ in ooo] == ["early"]


def test_this_branch_against_live_history_2026_12_12():
    """The live history as of 2026-12-12 (supabase list_migrations): every
    file on build/round7 is live, and nothing live is missing here."""
    live_names = """core rpc storage jobs service erase_push upkeep realtime claim photo_edit
        push_register photo_safety photo_safety_enforce map_pins_cell_c_collation welcome_emails
        anon_read attach_service_photos avatars no_client_deletes profile_name comment_author
        delete_account_held_dog pins blocks_key abuse_limits photo_columns low_privacy held_images
        app_errors photo_rules meet_offers advisor_hygiene attached_objects""".split()
    folder = Path(__file__).resolve().parents[1] / "supabase" / "migrations"
    local = [m for m in db_push.local_migrations(folder) if m[0] <= "20261211101600"]
    pending, unknown, _ = db_push.plan(local, [(str(i), n) for i, n in enumerate(live_names)])
    assert pending == [] and unknown == []


@pytest.mark.skipif(not shutil.which("psql") or not os.environ.get("DB_PUSH_TEST_URL"),
                    reason="needs psql and DB_PUSH_TEST_URL (an empty scratch database)")
def test_apply_against_postgres(tmp_path):
    url = os.environ["DB_PUSH_TEST_URL"]
    run = lambda sql: subprocess.run(["psql", url, "-X", "-v", "ON_ERROR_STOP=1", "-qc", sql], check=True)
    run("drop schema if exists supabase_migrations cascade; drop table if exists t_one, t_two;"
        "create schema supabase_migrations;"
        "create table supabase_migrations.schema_migrations (version text primary key, statements text[], name text);"
        "insert into supabase_migrations.schema_migrations values ('99990101000000', null, 'one');"
        "create table t_one ();")
    (tmp_path / "20260101000000_one.sql").write_text("create table t_one ();\n")
    (tmp_path / "20260102000000_two.sql").write_text("create table t_two (id int);\n")
    (tmp_path / "20260103000000_bad.sql").write_text("create table t_three (id int);\nselect nope;\n")
    env = {**os.environ, "SUPABASE_DB_URL": url}
    script = str(Path(__file__).with_name("db_push.py"))
    listed = subprocess.run([sys.executable, script, "--migrations", str(tmp_path)],
                            env=env, capture_output=True, text=True)
    assert listed.returncode == 0 and "20260102000000_two" in listed.stdout
    applied = subprocess.run([sys.executable, script, "--apply", "--migrations", str(tmp_path)],
                             env=env, capture_output=True, text=True)
    assert applied.returncode != 0  # the bad file stops the run
    out = subprocess.run(["psql", url, "-X", "-At", "-c",
                          "select string_agg(name, ',' order by name) from supabase_migrations.schema_migrations;"
                          "select to_regclass('t_two') is not null, to_regclass('t_three') is not null"],
                         capture_output=True, text=True, check=True).stdout.split()
    assert out == ["one,two", "t|f"]  # two applied with its row; bad left nothing


def test_this_branch_against_live_history_2026_12_15():
    """12-15: Duet applied two migrations on 12-13 with no file (ops alerts; General read the
    live history). With their files here, nothing is pending and nothing live is unknown."""
    live_names = """core rpc storage jobs service erase_push upkeep realtime claim photo_edit
        push_register photo_safety photo_safety_enforce map_pins_cell_c_collation welcome_emails
        anon_read attach_service_photos avatars no_client_deletes profile_name comment_author
        delete_account_held_dog pins blocks_key abuse_limits photo_columns low_privacy held_images
        app_errors photo_rules meet_offers advisor_hygiene attached_objects
        ops_alerts_signup_and_error_feeds ops_alert_ingest_rpc""".split()
    folder = Path(__file__).resolve().parents[1] / "supabase" / "migrations"
    local = [m for m in db_push.local_migrations(folder) if m[0] <= "20261213040230"]
    pending, unknown, ooo = db_push.plan(local, [(str(i), n) for i, n in enumerate(live_names)])
    assert pending == [] and unknown == [] and ooo == []

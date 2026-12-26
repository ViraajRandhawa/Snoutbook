"""The parts of a restore that need no database: which project, which list, which photos."""

from __future__ import annotations

import http.server
import json
import pathlib
import threading

import pytest
import restore_project as r

LIVE, NEW = "liveliveliveliveliv1", "newnewnewnewnewnewn2"
POOLER = "postgresql://postgres.{}:pw@pooler.example:5432/postgres"
DIRECT = "postgresql://postgres:pw@db.{}.supabase.co:5432/postgres"
API = "https://{}.supabase.co/\n"


@pytest.fixture
def new(tmp_path: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> pathlib.Path:
    live, new = tmp_path / "live", tmp_path / "new"
    live.mkdir()
    new.mkdir()
    (live / "db-url").write_text(POOLER.format(LIVE))
    (new / "db-url").write_text(POOLER.format(NEW))
    (new / "url").write_text(API.format(NEW))
    monkeypatch.setattr(r.b, "SECRETS", live)
    return new


@pytest.mark.parametrize("db", [POOLER, DIRECT])
def test_a_new_project_is_let_through(new: pathlib.Path, db: str) -> None:
    (new / "db-url").write_text(db.format(NEW))
    r.refuse_live(new)


@pytest.mark.parametrize(("name", "text"), [
    ("db-url", POOLER.format(LIVE).replace(":pw@", ":other@")),
    ("db-url", DIRECT.format(LIVE)),
    ("url", API.format(LIVE)),
    ("db-url", POOLER.format("another1another2anot")),
])
def test_the_live_project_or_a_mix_of_two_is_refused(new: pathlib.Path, name: str, text: str) -> None:
    (new / name).write_text(text)
    with pytest.raises(SystemExit, match="refused"):
        r.refuse_live(new)


def test_without_berrys_files_the_old_project_must_be_named(new: pathlib.Path) -> None:
    (r.b.SECRETS / "db-url").unlink()
    with pytest.raises(SystemExit, match="--old-project"):
        r.refuse_live(new)
    r.refuse_live(new, LIVE)
    with pytest.raises(SystemExit, match="refused"):
        r.refuse_live(new, NEW)


@pytest.mark.parametrize("ids", [{}, {"accounts": [], "dogs": ["d"]}, {"accounts": ["a"], "dogs": []}])
def test_an_empty_list_is_refused(ids: dict) -> None:
    with pytest.raises(SystemExit, match="after the trouble"):
        r.bye_sql(ids, 0)


def lacks(had: dict | None, **bye: int) -> dict:
    return {"had": had, **{k: ["x"] * bye.get(k, 0) for k in ("accounts", "dogs", "photos")}}


def test_what_people_can_have_deleted() -> None:
    r.plausible(lacks({"accounts": 11, "dogs": 20, "photos": 45}, accounts=3, dogs=4, photos=9))
    for kind, n in (("accounts", 4), ("dogs", 5), ("photos", 10)):
        with pytest.raises(SystemExit, match="after the trouble"):
            r.plausible(lacks({"accounts": 11, "dogs": 20, "photos": 45}, **{kind: n}))


@pytest.mark.parametrize("had", [None, {"accounts": 3}])
def test_go_on_without_rows_is_refused(had: dict | None) -> None:
    with pytest.raises(SystemExit, match="never loaded"):
        r.plausible(lacks(had))


def test_missing_photo_files_stop_it_before_anything_is_written(
    new: pathlib.Path, tmp_path: pathlib.Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    c = tmp_path / "from-drive/db/20261226T000000Z"
    c.mkdir(parents=True)
    (c / "meta.json").write_text("{}")
    (c / "photos.jsonl").write_text("".join(json.dumps({"id": f"{i:036d}", "version": "v"}) + "\n" for i in range(6)))
    monkeypatch.setattr(r.b, "DEST", tmp_path)
    monkeypatch.setattr(r, "psql", lambda *_a: pytest.fail("touched the project"))
    with pytest.raises(SystemExit, match="6 of 6 photo files are not in .*from-drive/photos"):
        r.main([str(new), str(c), str(tmp_path / "list.json")])


def test_photos_of_what_was_deleted_are_not_uploaded() -> None:
    gone = {"dog1", "photo2", "account3"}
    names = ["dog1/a.jpg", "dog2/photo2.jpg", "account3/x.jpg", "dog2/b.jpg", "dog10/a.jpg"]
    assert [n for n in names if r.wanted({"name": n}, gone)] == ["dog2/b.jpg", "dog10/a.jpg"]


def test_upload_and_a_damaged_file(tmp_path: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    got: list[tuple[str, str, bytes]] = []

    class Storage(http.server.BaseHTTPRequestHandler):
        def do_POST(self) -> None:  # noqa: N802
            body = self.rfile.read(int(self.headers["Content-Length"]))
            got.append((self.path, self.headers["Content-Type"], body))
            self.send_response(200)
            self.end_headers()

        def log_message(self, *_a: object) -> None: ...

    s = http.server.HTTPServer(("127.0.0.1", 0), Storage)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    monkeypatch.setattr(r.b, "DEST", tmp_path)
    (tmp_path / "photos").mkdir()
    o = {"id": "0" * 36, "version": "v1", "bucket": "dog-photos", "name": "d g/p.jpg", "size": 3, "etag": None}
    r.b.photo_file(o).write_bytes(b"abc")
    url = f"http://127.0.0.1:{s.server_port}"
    assert r.upload(url, "k", o)
    assert got == [("/storage/v1/object/dog-photos/d%20g/p.jpg", "image/jpeg", b"abc")]
    r.b.photo_file(o).write_bytes(b"ab")
    assert not r.upload(url, "k", o)
    assert len(got) == 1
    s.shutdown()


def test_a_quote_in_a_name_stays_text() -> None:
    q = r.owners_sql([{"bucket": "b", "name": "it's", "owner": "o"}])
    assert "it''s" in q
    assert json.loads(q.split("('", 1)[1].split("'::jsonb", 1)[0].replace("''", "'"))[0]["name"] == "it's"

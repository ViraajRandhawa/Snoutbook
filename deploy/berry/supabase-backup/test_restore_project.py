"""The parts of a restore that need no database: which project, which list, which photos."""

from __future__ import annotations

import http.server
import json
import pathlib
import threading

import pytest
import restore_project as r

LIVE = "postgresql://postgres.liveref:pw@pooler.example:5432/postgres"


@pytest.fixture
def new(tmp_path: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> pathlib.Path:
    live, new = tmp_path / "live", tmp_path / "new"
    live.mkdir()
    new.mkdir()
    (live / "db-url").write_text(LIVE)
    (new / "db-url").write_text(LIVE.replace("liveref", "newref"))
    (new / "url").write_text("https://new.example\n")
    monkeypatch.setattr(r.b, "SECRETS", live)
    monkeypatch.setattr(r.b, "project_url", lambda: "https://live.example")
    return new


def test_a_new_project_is_let_through(new: pathlib.Path) -> None:
    r.refuse_live(new)


@pytest.mark.parametrize(("name", "text"), [("db-url", LIVE.replace(":pw@", ":other@")), ("url", "https://live.example/")])
def test_the_live_project_is_refused(new: pathlib.Path, name: str, text: str) -> None:
    (new / name).write_text(text)
    with pytest.raises(SystemExit, match="refused"):
        r.refuse_live(new)


@pytest.mark.parametrize("ids", [{}, {"accounts": [], "dogs": ["d"]}, {"accounts": ["a"], "dogs": []}])
def test_an_empty_list_is_refused(ids: dict) -> None:
    with pytest.raises(SystemExit, match="after the trouble"):
        r.again_sql(ids)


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

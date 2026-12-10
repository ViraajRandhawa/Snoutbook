"""Supabase Storage over its REST API with the service-role key.

Photos live in the ``dog-photos`` bucket as ``<dogId>/<photoId>.jpg``
(``supabase/migrations/..._storage.sql``). The service reads them to embed and
removes them when a dog is erased. The key is read from a file, never logged.
"""

from __future__ import annotations

from typing import Any

from app.admin.supa.db import read_secret
from app.errors import NotFound

BUCKET = "dog-photos"
# Held photos (ADR-0052): private, read only by the service and its review CLI.
HELD_BUCKET = "dog-photos-held"
AVATAR_BUCKET = "avatars"  # profile photos (migration ..._avatars.sql)


def object_name(storage_path: str) -> str | None:
    """``dogs/<dog>/photos/<photo>.jpg`` (canonical_storage_path) -> ``<dog>/<photo>.jpg``."""
    parts = storage_path.split("/")
    if (
        len(parts) != 4
        or parts[0] != "dogs"
        or parts[2] != "photos"
        or not parts[3].endswith(".jpg")
    ):
        return None
    if not parts[1] or parts[3] == ".jpg" or ".." in storage_path:
        return None
    return f"{parts[1]}/{parts[3]}"


class Storage:
    def __init__(self, url: str, key: str, *, client: Any = None) -> None:  # noqa: ANN401
        import httpx

        self._base = url.rstrip("/") + "/storage/v1"
        self._http = client or httpx.Client(
            timeout=20.0, headers={"Authorization": f"Bearer {key}", "apikey": key}
        )

    @classmethod
    def from_settings(cls, url: str, key_file: str) -> Storage:
        if not url:
            raise RuntimeError("SUPABASE_URL is not set")
        return cls(url, read_secret(key_file, "SUPABASE_SERVICE_KEY_FILE"))

    def download(self, name: str, *, bucket: str = BUCKET) -> bytes:
        r = self._http.get(f"{self._base}/object/authenticated/{bucket}/{name}")
        if r.status_code in (400, 404):
            raise NotFound(f"No image at {name}")
        r.raise_for_status()
        return bytes(r.content)

    def upload(self, name: str, data: bytes, *, bucket: str = BUCKET, max_age: int = 3600) -> None:
        """Put ``name`` (overwriting), already JPEG. A short CDN max-age: a photo
        taken down must stop being served soon (ADR-0052)."""
        r = self._http.post(
            f"{self._base}/object/{bucket}/{name}",
            content=data,
            headers={
                "Content-Type": "image/jpeg",
                "x-upsert": "true",
                "cache-control": f"max-age={max_age}",
            },
        )
        r.raise_for_status()

    def list_names(self, prefix: str, *, bucket: str = BUCKET) -> list[str]:
        """Object names directly under ``prefix/`` (one dog's photos: never many)."""
        r = self._http.post(
            f"{self._base}/object/list/{bucket}",
            json={"prefix": prefix, "limit": 1000, "offset": 0},
        )
        r.raise_for_status()
        return [f"{prefix}/{o['name']}" for o in r.json() if o.get("id")]

    def remove(self, names: list[str], *, bucket: str = BUCKET) -> None:
        if names:
            r = self._http.request(
                "DELETE", f"{self._base}/object/{bucket}", json={"prefixes": names}
            )
            r.raise_for_status()

    def sign(self, name: str, *, bucket: str, seconds: int) -> str:
        """A link to one object that works for ``seconds`` (the review CLI)."""
        url = f"{self._base}/object/sign/{bucket}/{name}"
        r = self._http.post(url, json={"expiresIn": seconds})
        r.raise_for_status()
        return self._base + str(r.json()["signedURL"])

    def remove_dog(self, dog_id: str) -> None:
        """Every object of one dog, public and held."""
        for bucket in (BUCKET, HELD_BUCKET):
            self.remove(self.list_names(dog_id, bucket=bucket), bucket=bucket)

    def move(self, name: str, *, src: str, dst: str) -> None:
        """Copy then delete (a move across buckets), for holds and approvals."""
        self.upload(name, self.download(name, bucket=src), bucket=dst)
        self.remove([name], bucket=src)

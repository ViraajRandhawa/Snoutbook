"""Client images are JPEG only (H8, M39) and stored without metadata (L24)."""

from __future__ import annotations

from io import BytesIO

import pytest
from PIL import Image

from app.errors import InvalidImage
from app.jpeg_meta import strip_jpeg_metadata
from app.pipeline.base import decode_image


def picture(fmt: str, **save: object) -> bytes:
    buffer = BytesIO()
    Image.new("RGB", (32, 24), (90, 60, 30)).save(buffer, format=fmt, **save)
    return buffer.getvalue()


def with_gps() -> bytes:
    exif = Image.Exif()
    exif[0x8825] = {2: (28.0, 36.0, 0.0), 4: (77.0, 12.0, 0.0)}  # GPS IFD
    exif[0x010F] = "PhoneMaker"
    exif[0x9286] = "owner name in a comment"
    return picture("JPEG", exif=exif, comment=b"a secret comment", quality=90)


@pytest.mark.parametrize("fmt", ["PNG", "GIF", "BMP", "TIFF", "WEBP"])
def test_a_client_image_that_isnt_jpeg_is_refused(fmt: str) -> None:
    with pytest.raises(InvalidImage):
        decode_image(picture(fmt))


def test_a_jpeg_decodes_and_stored_images_may_be_any_format() -> None:
    assert decode_image(picture("JPEG")).size == (32, 24)
    assert decode_image(picture("PNG"), formats=None).size == (32, 24)


def test_metadata_is_dropped_and_the_picture_is_kept_byte_for_byte() -> None:
    data = with_gps()
    assert b"PhoneMaker" in data and b"a secret comment" in data
    clean = strip_jpeg_metadata(data)
    assert b"PhoneMaker" not in clean and b"a secret comment" not in clean
    assert b"owner name" not in clean
    image = Image.open(BytesIO(clean))
    assert not image.getexif() and "comment" not in image.info
    # The image data (from the start of scan) is untouched: no re-encode.
    sos = data.index(b"\xff\xda")
    assert clean.endswith(data[sos:])
    assert Image.open(BytesIO(clean)).tobytes() == Image.open(BytesIO(data)).tobytes()


def test_a_clean_jpeg_keeps_its_jfif_and_icc_blocks() -> None:
    icc = b"\x00" * 128 + b"acsp" + b"\x00" * 100
    data = picture("JPEG", icc_profile=icc)
    clean = strip_jpeg_metadata(data)
    assert clean == data  # JFIF + ICC only: nothing to drop
    assert Image.open(BytesIO(clean)).info.get("icc_profile") == icc


@pytest.mark.parametrize(
    "junk", [b"", b"not a jpeg", b"\xff\xd8\xff\xe1\x00", b"\xff\xd8\x00\x00\x00"]
)
def test_what_it_cannot_walk_comes_back_unchanged(junk: bytes) -> None:
    assert strip_jpeg_metadata(junk) == junk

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


def _segment(marker: int, payload: bytes) -> bytes:
    return bytes([0xFF, marker]) + (len(payload) + 2).to_bytes(2, "big") + payload


@pytest.mark.parametrize(
    ("marker", "payload", "kept"),
    [
        (0xE0, b"JFIF\0\x01\x02\x01\0\x48\0\x48\0\0", True),
        (0xE0, b"JFIF\0\x01\x02\x01\0\x48\0\x48\x01\x01\xff\0\0", False),  # a thumbnail
        (0xE0, b"JFXX\0\x10thumb", False),  # a thumbnail from before a crop
        (0xE2, b"ICC_PROFILE\0\x01\x01", True),
        (0xEE, b"Adobe\0\x64\0\0\0\0\x01", True),
        (0xE0, b"GPS 12.97N 77.59E", False),  # a kept number, not its id
        (0xE2, b"FPXR\0owner name", False),
        (0xEE, b"Adobf owner name", False),
    ],
)
def test_jfif_icc_and_adobe_blocks_are_kept_only_with_their_ids(
    marker: int, payload: bytes, kept: bool
) -> None:
    data = picture("JPEG")
    sent = data[:2] + _segment(marker, payload) + data[2:]
    clean = strip_jpeg_metadata(sent)
    assert clean == (sent if kept else data)


@pytest.mark.parametrize(
    "junk",
    [
        b"",
        b"not a jpeg",
        b"\xff\xd8\xff\xe1\x00",  # a length cut short
        b"\xff\xd8\x00\x00\x00",  # no marker at all
        b"\xff\xd8\xff\xe1\x00\x01GPS",  # a length under 2
        b"\xff\xd8\xff\xe1\x00\x40GPS",  # a length past the end
        b"\xff\xd8\xff\xfe\x00\x05GPS\xff\xd9",  # no image data
    ],
)
def test_what_it_cannot_walk_is_refused_not_stored_as_sent(junk: bytes) -> None:
    # sb15's audit of #134: it used to return these unchanged, metadata and all.
    with pytest.raises(InvalidImage):
        strip_jpeg_metadata(junk)


def test_no_end_of_image_is_refused() -> None:
    data = with_gps()
    with pytest.raises(InvalidImage):
        strip_jpeg_metadata(data[: data.rindex(b"\xff\xd9")])


def test_a_junk_byte_before_the_exif_still_drops_the_exif() -> None:
    data = with_gps()
    app1 = data.index(b"\xff\xe1")
    tricked = data[:app1] + b"\x00" + data[app1:]
    Image.open(BytesIO(tricked)).load()  # Pillow skips the junk byte and decodes it
    clean = strip_jpeg_metadata(tricked)
    assert b"PhoneMaker" not in clean and b"owner name" not in clean
    assert Image.open(BytesIO(clean)).tobytes() == Image.open(BytesIO(data)).tobytes()


def test_nothing_after_the_end_of_image_is_kept() -> None:
    data = with_gps()
    clean = strip_jpeg_metadata(data + b"GPS 28.6,77.2 hidden after EOI")
    assert clean.endswith(b"\xff\xd9") and b"hidden" not in clean
    assert clean == strip_jpeg_metadata(data)


def test_metadata_between_progressive_scans_is_dropped() -> None:
    data = picture("JPEG", progressive=True, quality=90)
    second = data.index(b"\xff\xda", data.index(b"\xff\xda") + 2)
    comment = b"\xff\xfe\x00\x0eowner secret"
    tricked = data[:second] + comment + data[second:]
    clean = strip_jpeg_metadata(tricked)
    assert b"owner secret" not in clean and clean == strip_jpeg_metadata(data)
    assert Image.open(BytesIO(clean)).tobytes() == Image.open(BytesIO(data)).tobytes()

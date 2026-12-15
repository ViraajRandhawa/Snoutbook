"""Drop a JPEG's metadata without re-encoding it (Duet L24).

The app strips EXIF before it uploads (ADR-0014), but the service stored the
bytes it was sent, so a modified client could leave GPS, device serials or
names in a public photo. This walks the JPEG's segments, between scans as well
as before the first, and leaves out APP1 (EXIF, XMP), APP13 (IPTC), comments and
the other APPn blocks. It keeps APP0 (JFIF, without a thumbnail), APP2 (the ICC colour profile) and
APP14 (Adobe: how the colours are stored), each only when it carries that
block's id, so nothing else can ride in under those numbers (sb15's review of
#186). The image data itself is copied byte
for byte, and nothing after the end-of-image marker is kept.

It fails closed (sb15's audit of #134): a file it cannot walk to its end is
refused with InvalidImage, never stored as sent. Stray bytes between segments,
which decoders skip, are skipped and dropped here too, so they cannot hide a
metadata block from the walk.
"""

from __future__ import annotations

from app.errors import InvalidImage

# The APPn blocks kept, by the ids they must start with. No JFXX: it holds a
# thumbnail, which can show the picture from before a crop (sb15, #192).
_KEEP_APP = {
    0xE0: (b"JFIF\0",),
    0xE2: (b"ICC_PROFILE\0",),
    0xEE: (b"Adobe",),
}
_JFIF_LEN = 14  # id, version, units, densities, thumbnail size 0 x 0
_SOS, _EOI, _COM = 0xDA, 0xD9, 0xFE


def _refuse(why: str) -> InvalidImage:
    return InvalidImage("Not a photo we can use.", detail={"reason": "unreadable_jpeg", "at": why})


def _scan_end(data: bytes, i: int) -> int:
    """Index of the marker that ends the entropy-coded data starting at ``i``."""
    n = len(data)
    while True:
        j = data.find(b"\xff", i)
        if j < 0 or j + 1 >= n:
            raise _refuse("no end of image")
        m = data[j + 1]
        if m == 0x00 or 0xD0 <= m <= 0xD7:  # a stuffed 0xFF or a restart marker
            i = j + 2
        elif m == 0xFF:  # fill bytes before a marker
            i = j + 1
        else:
            return j


def _kept(marker: int, payload: bytes) -> bool:
    """Whether a segment with this marker and payload stays in the output."""
    if marker == _COM:
        return False
    if marker == 0xE0 and len(payload) != _JFIF_LEN:  # JFIF with its own thumbnail
        return False
    if 0xE0 <= marker <= 0xEF:
        return payload.startswith(_KEEP_APP.get(marker, ()))
    return True


def strip_jpeg_metadata(data: bytes) -> bytes:
    """``data`` without its metadata segments or anything after EOI.

    Raises InvalidImage when ``data`` isn't a JPEG this can walk from SOI to EOI.
    """
    if data[:2] != b"\xff\xd8":
        raise _refuse("no start of image")
    out = bytearray(data[:2])
    i, n, scans = 2, len(data), 0
    while True:
        i = data.find(b"\xff", i)  # stray bytes up to the next marker are dropped
        if i < 0 or i + 1 >= n:
            raise _refuse("no end of image")
        marker = data[i + 1]
        if marker in (0x00, 0xFF):  # a stray 0xFF, or fill before a marker
            i += 1
            continue
        if marker == _EOI:
            if not scans:
                raise _refuse("no image data")
            out += b"\xff\xd9"
            return bytes(out)
        if 0xD0 <= marker <= 0xD7 or marker == 0x01:  # markers without a length
            out += data[i : i + 2]
            i += 2
            continue
        length = int.from_bytes(data[i + 2 : i + 4], "big")
        end = i + 2 + length
        if i + 4 > n or length < 2 or end > n:
            raise _refuse("bad segment length")
        if _kept(marker, data[i + 4 : end]):
            out += data[i:end]
        i = end
        if marker == _SOS:
            scans += 1
            j = _scan_end(data, i)
            out += data[i:j]
            i = j

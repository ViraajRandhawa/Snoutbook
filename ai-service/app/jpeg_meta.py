"""Drop a JPEG's metadata without re-encoding it (Duet L24).

The app strips EXIF before it uploads (ADR-0014), but the service stored the
bytes it was sent, so a modified client could leave GPS, device serials or
names in a public photo. This walks the JPEG's segments up to the image data and
leaves out APP1 (EXIF, XMP), APP13 (IPTC), comments and the other APPn blocks.
It keeps APP0 (JFIF), APP2 (the ICC colour profile) and APP14 (Adobe: how the
colours are stored). The image data itself is copied byte for byte.
"""

from __future__ import annotations

_KEEP_APP = {0xE0, 0xE2, 0xEE}
_SOS, _COM = 0xDA, 0xFE


def strip_jpeg_metadata(data: bytes) -> bytes:
    """``data`` without its metadata segments; unchanged if it isn't a JPEG we can walk."""
    if data[:2] != b"\xff\xd8":
        return data
    out = bytearray(data[:2])
    i, n = 2, len(data)
    while i + 4 <= n:
        if data[i] != 0xFF:
            return data  # not a marker where one must be: leave it to the decoder
        marker = data[i + 1]
        if marker == 0xFF:  # fill byte
            i += 1
            continue
        if marker == _SOS:
            out += data[i:]
            return bytes(out)
        if 0xD0 <= marker <= 0xD9 or marker == 0x01:  # markers without a length
            out += data[i : i + 2]
            i += 2
            continue
        length = int.from_bytes(data[i + 2 : i + 4], "big")
        if length < 2 or i + 2 + length > n:
            return data
        if not ((0xE0 <= marker <= 0xEF and marker not in _KEEP_APP) or marker == _COM):
            out += data[i : i + 2 + length]
        i += 2 + length
    return data

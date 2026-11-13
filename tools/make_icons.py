"""Generate the Snoutbook app-icon set for iOS and Android from one drawn master.

Replaces Flutter's stock icon, which both stores flag (and Apple rejects). The
mark is a paw whose main pad carries fingerprint ridges — paw + fingerprint is
the whole product in one shape: a dog's identity, held the way a person's is.

Palette is the app's own (lib/core/theme/app_colors.dart): honey primary on
cream, so the icon and the first screen agree.

Run:  python tools/make_icons.py
Deps: pillow  (`pip install pillow`)

iOS icons are flattened onto opaque cream — App Store Connect rejects any icon
with an alpha channel, and a PNG saved from an RGBA canvas keeps one even when
nothing is actually transparent.
"""

from __future__ import annotations

import json
import math
from pathlib import Path

from PIL import Image, ImageDraw

REPO = Path(__file__).resolve().parent.parent
IOS_ICONSET = REPO / "app/ios/Runner/Assets.xcassets/AppIcon.appiconset"
ANDROID_RES = REPO / "app/android/app/src/main/res"

HONEY = (224, 122, 63)
HONEY_DEEP = (193, 95, 42)
CREAM = (255, 246, 236)
COCOA = (75, 58, 49)

SS = 4  # supersample factor; drawn big, then reduced with LANCZOS
MASTER = 1024


def _lerp(a: tuple[int, ...], b: tuple[int, ...], t: float) -> tuple[int, ...]:
    return tuple(int(round(x + (y - x) * t)) for x, y in zip(a, b))


def _toe(size: int, cx: float, cy: float, rw: float, rh: float, tilt: float, ink) -> Image.Image:
    """One toe as its own layer, so it can be rotated (PIL cannot tilt an ellipse)."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(layer).ellipse([cx - rw, cy - rh, cx + rw, cy + rh], fill=(*ink, 255))
    if tilt:
        layer = layer.rotate(tilt, resample=Image.BICUBIC, center=(cx, cy))
    return layer


def draw_master(
    size: int = MASTER * SS,
    *,
    bg: bool = True,
    ink: tuple[int, int, int] | None = None,
    ridge: tuple[int, int, int] | None = None,
    scale: float | None = None,
) -> Image.Image:
    """The paw mark. ``bg=False`` yields a transparent-background foreground
    layer for Android's adaptive icon.

    Laid out in fractions of the canvas so the proportions hold at any size.

    ``ink``, ``ridge`` and ``scale`` override the colours and the safe-zone
    inset for callers that need the mark on some other field — the Play feature
    graphic wants a cream paw with honey ridges on honey, which is neither of
    the two icon cases. Defaults reproduce the icon behaviour exactly, so the
    icon pipeline is unaffected.
    """
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    if bg:
        # Vertical honey gradient.
        for y in range(size):
            d.line([(0, y), (size, y)], fill=(*_lerp(HONEY, HONEY_DEEP, y / size), 255))

    if ink is None:
        ink = CREAM if bg else HONEY
    if ridge is None:
        ridge = HONEY_DEEP if bg else CREAM
    ridge_col = ridge
    # Adaptive icons are masked to a circle (and launchers may crop further), so
    # the foreground layer is drawn smaller and centred in the 108dp safe zone.
    k = scale if scale is not None else (1.0 if bg else 0.70)
    mid = 0.5

    def px(fx: float, fy: float) -> tuple[float, float]:
        """Fraction -> pixels, scaled about the canvas centre."""
        return (size * (mid + (fx - mid) * k), size * (mid + (fy - mid) * k))

    # --- main pad -----------------------------------------------------------
    pad_cx, pad_cy = px(0.5, 0.635)
    pad_rw, pad_rh = size * 0.215 * k, size * 0.185 * k
    pad_box = [pad_cx - pad_rw, pad_cy - pad_rh, pad_cx + pad_rw, pad_cy + pad_rh]
    d.ellipse(pad_box, fill=(*ink, 255))

    # --- fingerprint ridges inside the pad ----------------------------------
    # Nested arches (not a bullseye) so it reads as a fingerprint loop, then
    # clipped to the pad so nothing spills onto the background.
    ridge = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    rd = ImageDraw.Draw(ridge)
    n = 6
    # Sat low in the pad so the open ends of the arches run out into the pad's
    # own curve instead of stopping flat in empty space.
    drop = pad_rh * 0.38
    for i in range(n):
        f = 0.20 + 0.92 * (i + 1) / n
        rw, rh = pad_rw * f * 0.95, pad_rh * f * 1.05
        rd.arc(
            [pad_cx - rw, pad_cy - rh + drop, pad_cx + rw, pad_cy + rh + drop],
            start=182,
            end=358,
            fill=(*ridge_col, 255),
            width=max(2, int(size * 0.0105 * k)),
        )
    pad_mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(pad_mask).ellipse(
        [pad_cx - pad_rw * 0.97, pad_cy - pad_rh * 0.97,
         pad_cx + pad_rw * 0.97, pad_cy + pad_rh * 0.97],
        fill=255,
    )
    r, g, b, a = ridge.split()
    ridge.putalpha(Image.composite(a, Image.new("L", (size, size), 0), pad_mask))
    img.alpha_composite(ridge)

    # --- toes ---------------------------------------------------------------
    # Four toes: inner pair higher and upright, outer pair lower and splayed.
    toe_rw, toe_rh = size * 0.068 * k, size * 0.088 * k
    for fx, fy, tilt, sw in (
        (0.235, 0.315, 22, 0.95),
        (0.400, 0.240, 7, 1.0),
        (0.600, 0.240, -7, 1.0),
        (0.765, 0.315, -22, 0.95),
    ):
        tx, ty = px(fx, fy)
        img.alpha_composite(_toe(size, tx, ty, toe_rw * sw, toe_rh * sw, tilt, ink))

    return img


def _write_png(img: Image.Image, path: Path, *, opaque_bg: tuple[int, int, int] | None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if opaque_bg is not None:
        flat = Image.new("RGB", img.size, opaque_bg)
        flat.paste(img, (0, 0), img)
        flat.save(path, "PNG", optimize=True)
    else:
        img.save(path, "PNG", optimize=True)


def build_ios(master: Image.Image) -> int:
    contents = json.loads((IOS_ICONSET / "Contents.json").read_text())
    wanted: dict[str, int] = {}
    for e in contents["images"]:
        fn = e.get("filename")
        if not fn:
            continue
        base = float(e["size"].split("x")[0])
        px = int(round(base * float(e["scale"].rstrip("x"))))
        wanted[fn] = max(wanted.get(fn, 0), px)
    for fn, px in sorted(wanted.items()):
        # Opaque: App Store Connect rejects icons carrying an alpha channel.
        _write_png(master.resize((px, px), Image.LANCZOS), IOS_ICONSET / fn, opaque_bg=CREAM)
    return len(wanted)


ANDROID_DENSITIES = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}
# Adaptive-icon layers are 108dp with only the middle 72dp guaranteed visible.
ADAPTIVE = {k: int(v * 108 / 48) for k, v in ANDROID_DENSITIES.items()}


def build_android(master: Image.Image, foreground: Image.Image) -> int:
    n = 0
    for folder, px in ANDROID_DENSITIES.items():
        _write_png(
            master.resize((px, px), Image.LANCZOS),
            ANDROID_RES / folder / "ic_launcher.png",
            opaque_bg=CREAM,
        )
        n += 1
    for folder, px in ADAPTIVE.items():
        _write_png(
            foreground.resize((px, px), Image.LANCZOS),
            ANDROID_RES / folder / "ic_launcher_foreground.png",
            opaque_bg=None,  # foreground layer must stay transparent
        )
        n += 1

    # Adaptive icon descriptor + its background colour.
    (ANDROID_RES / "mipmap-anydpi-v26").mkdir(parents=True, exist_ok=True)
    (ANDROID_RES / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        "</adaptive-icon>\n"
    )
    (ANDROID_RES / "values").mkdir(parents=True, exist_ok=True)
    (ANDROID_RES / "values/ic_launcher_background.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<resources>\n"
        '    <color name="ic_launcher_background">#FFF6EC</color>\n'
        "</resources>\n"
    )
    return n


def main() -> None:
    print("drawing master…")
    master = draw_master().resize((MASTER, MASTER), Image.LANCZOS)
    fg = draw_master(bg=False).resize((MASTER, MASTER), Image.LANCZOS)

    store = REPO / "docs/06-operations/store-submission/assets"
    store.mkdir(parents=True, exist_ok=True)
    # 1024 store icon, opaque, no alpha — the exact asset both consoles ask for.
    _write_png(master, store / "app-icon-1024.png", opaque_bg=CREAM)
    print(f"  store icon -> {store / 'app-icon-1024.png'}")

    print(f"iOS:     {build_ios(master)} icons -> {IOS_ICONSET}")
    print(f"Android: {build_android(master, fg)} icons -> {ANDROID_RES}")
    print("done")


if __name__ == "__main__":
    main()

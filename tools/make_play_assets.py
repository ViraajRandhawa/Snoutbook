"""Generate the Google Play store graphics Snoutbook's listing is missing.

Play asks for three things the App Store does not, and refuses the listing
without them:

  * a **512 x 512** app icon, 32-bit PNG (Apple's is 1024 and must have *no*
    alpha; Play's wants the alpha channel present, so they cannot be the same
    file),
  * a **1024 x 500** feature graphic, mandatory even for a free app with no
    promotional placement, and
  * phone screenshots whose aspect ratio is **at most 2:1**.

That last one is why this file exists at all. The eight screenshots captured on
2026-07-31 are 1320 x 2868 — a 1:2.173 ratio, taken on a 6.9" iPhone, which
Apple accepts and **Play rejects**. `letterbox_screenshots()` pads them onto a
1320 x 2640 cream canvas rather than cropping: cropping 228 px off a phone
screenshot eats either the status bar or the primary action, and the cream
matches the app's own background so the pad reads as bezel, not as damage.

The paw mark is imported from `make_icons.py` rather than redrawn — one master,
so the icon on the listing and the icon on the phone can never drift apart.

Run:  python tools/make_play_assets.py
Deps: pillow
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

from make_icons import CREAM, HONEY, HONEY_DEEP, MASTER, SS, COCOA, _lerp, draw_master

REPO = Path(__file__).resolve().parent.parent
STORE = REPO / "docs/06-operations/store-submission/assets"
PLAY = STORE / "play"
SHOTS_IN = STORE / "screenshots"
SHOTS_OUT = PLAY / "screenshots"

# Play's phone-screenshot rules: each side 320–3840 px, aspect ratio no more
# than 2:1.
#
# The source captures are 1320 x 2868, a 1:2.173 ratio. Scaling cannot fix that
# — ratio is scale-invariant — so the canvas has to grow on one axis. It grows
# **horizontally**: widening to 1434 (= 2868 / 2) pads 57 px of cream down each
# side and keeps all 1320 x 2868 screenshot pixels untouched. Cropping to
# 1320 x 2640 was the alternative and would have cut 228 px, which on these
# captures is either the status bar or the primary action at the foot of the
# screen.
PLAY_MAX_RATIO = 2.0

FEATURE_W, FEATURE_H = 1024, 500

# Windows system fonts. Semibold for the wordmark, regular for the line under
# it — Play scales the feature graphic down hard in some placements, and a
# light weight disappears at that size.
FONT_BOLD = "C:/Windows/Fonts/seguisb.ttf"
FONT_BLACK = "C:/Windows/Fonts/seguibl.ttf"
FONT_REG = "C:/Windows/Fonts/segoeui.ttf"


def _font(path: str, size: int) -> ImageFont.FreeTypeFont:
    try:
        return ImageFont.truetype(path, size)
    except OSError:
        return ImageFont.load_default()


def build_play_icon(master: Image.Image) -> Path:
    """512 x 512, 32-bit PNG.

    Saved as RGBA with a fully opaque alpha channel: Play's spec says "32-bit
    PNG", and a 24-bit RGB file has been known to trip the uploader's format
    check even though nothing in the art is transparent.
    """
    icon = Image.new("RGB", master.size, CREAM)
    icon.paste(master, (0, 0), master)
    icon = icon.resize((512, 512), Image.LANCZOS).convert("RGBA")
    out = PLAY / "play-icon-512.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    icon.save(out, "PNG", optimize=True)
    return out


def _fit_font(
    draw: ImageDraw.ImageDraw, lines: str | list[str], path: str, max_w: int, start: int
) -> ImageFont.FreeTypeFont:
    """Largest size at or below ``start`` at which *every* line fits ``max_w``.

    The first cut of this graphic hard-coded the type sizes and the tagline ran
    off the right edge — invisible until the PNG was actually looked at. The
    second cut fitted only the line with the most *characters*, which is not the
    widest line: proportional type makes "Register once. Recognise them again."
    render wider than a longer string of narrow letters. Every line is measured.
    """
    if isinstance(lines, str):
        lines = [lines]
    size = start
    while size > 8:
        f = _font(path, size)
        if all(draw.textlength(t, font=f) <= max_w for t in lines):
            return f
        size -= 2
    return _font(path, 8)


def build_feature_graphic(master: Image.Image) -> Path:
    """1024 x 500 feature graphic.

    Play crops and overlays this differently across surfaces, so everything
    that carries meaning sits inside a generous margin and nothing important
    touches an edge. No screenshot-in-a-phone-frame composite: Play's own
    guidance discourages it, and it looks like a template.
    """
    ss = 3  # supersample, then reduce — keeps the type edges clean
    w, h = FEATURE_W * ss, FEATURE_H * ss
    margin = int(w * 0.055)
    img = Image.new("RGB", (w, h), HONEY)
    d = ImageDraw.Draw(img)

    # Vertical honey gradient, deeper toward the foot.
    for y in range(h):
        d.line([(0, y), (w, y)], fill=_lerp(HONEY, HONEY_DEEP, y / h))

    # One oversized paw bled off the right edge at very low contrast, so the
    # field is not a flat rectangle. Decoration must never compete with the
    # wordmark, hence 8% alpha and a position clear of the text block.
    ghost = draw_master(size=int(h * 1.5), bg=False, ink=CREAM, ridge=CREAM, scale=1.0)
    ghost.putalpha(ghost.split()[3].point(lambda a: int(a * 0.08)))
    img.paste(ghost, (int(w * 0.78), int(-h * 0.18)), ghost)

    # The mark itself: cream paw, honey ridges — the icon's own colourway, which
    # is why draw_master takes explicit colours rather than being redrawn here.
    mark_px = int(h * 0.56)
    mark = draw_master(size=mark_px * 2, bg=False, ink=CREAM, ridge=HONEY_DEEP, scale=1.0)
    mark = mark.resize((mark_px, mark_px), Image.LANCZOS)
    mark_x, mark_y = margin, (h - mark_px) // 2
    img.paste(mark, (mark_x, mark_y), mark)

    text_x = mark_x + mark_px + int(w * 0.04)
    avail = w - text_x - margin

    name = "Snoutbook"
    # Wording tracks listing-copy.md's short description rather than inventing a
    # new claim (Principle 5 — no confidence the app has not earned).
    tag1 = "Give a street dog a name that sticks."
    tag2 = "Register once. Recognise them again."

    f_name = _fit_font(d, name, FONT_BLACK, avail, int(h * 0.26))
    f_tag = _fit_font(d, [tag1, tag2], FONT_REG, avail, int(h * 0.095))

    n_box = d.textbbox((0, 0), name, font=f_name)
    t1_box = d.textbbox((0, 0), tag1, font=f_tag)
    t2_box = d.textbbox((0, 0), tag2, font=f_tag)
    gap = int(h * 0.05)
    lead = int(h * 0.03)
    block_h = (
        (n_box[3] - n_box[1]) + gap
        + (t1_box[3] - t1_box[1]) + lead
        + (t2_box[3] - t2_box[1])
    )
    y = (h - block_h) // 2

    d.text((text_x, y - n_box[1]), name, font=f_name, fill=CREAM)
    y += (n_box[3] - n_box[1]) + gap
    d.text((text_x, y - t1_box[1]), tag1, font=f_tag, fill=CREAM)
    y += (t1_box[3] - t1_box[1]) + lead
    d.text((text_x, y - t2_box[1]), tag2, font=f_tag, fill=CREAM)

    # Nothing may overflow: a silently clipped tagline is exactly the defect
    # this function shipped on its first run.
    widest = max(d.textlength(t, font=f) for t, f in ((name, f_name), (tag1, f_tag), (tag2, f_tag)))
    if text_x + widest > w - margin:
        raise SystemExit(
            f"feature graphic: text reaches {text_x + widest:.0f}px of {w}px, "
            f"inside the {margin}px safe margin"
        )

    img = img.resize((FEATURE_W, FEATURE_H), Image.LANCZOS)
    out = PLAY / "feature-graphic-1024x500.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    img.save(out, "PNG", optimize=True)
    return out


def letterbox_screenshots() -> list[tuple[str, str]]:
    """Pad each capture onto a canvas no taller than 2:1.

    Padded, never cropped and never rescaled — every source pixel is copied
    across 1:1 and the only change is cream margin, in the app's own background
    colour, so the result reads as bezel rather than as damage.
    """
    SHOTS_OUT.mkdir(parents=True, exist_ok=True)
    results: list[tuple[str, str]] = []
    for src in sorted(SHOTS_IN.glob("*.png")):
        shot = Image.open(src).convert("RGB")
        w, h = shot.size

        # Grow whichever axis is needed to bring the ratio inside 2:1. Portrait
        # captures widen; a hypothetical over-wide landscape one would gain
        # height by the same rule.
        cw = max(w, -(-h // 2))          # ceil(h / 2)
        ch = max(h, -(-w // 2))          # ceil(w / 2)

        if not (320 <= cw <= 3840 and 320 <= ch <= 3840):
            raise SystemExit(
                f"{src.name} pads to {cw}x{ch}, outside Play's 320–3840 px range. "
                "Recapture at a size that fits."
            )

        canvas = Image.new("RGB", (cw, ch), CREAM)
        canvas.paste(shot, ((cw - w) // 2, (ch - h) // 2))
        out = SHOTS_OUT / src.name
        canvas.save(out, "PNG", optimize=True)
        results.append((src.name, f"{cw}x{ch}  ratio 1:{ch / cw:.3f}"))
    return results


def main() -> None:
    print("drawing master…")
    master = draw_master().resize((MASTER, MASTER), Image.LANCZOS)

    print(f"  play icon      -> {build_play_icon(master).relative_to(REPO)}")
    print(f"  feature graphic-> {build_feature_graphic(master).relative_to(REPO)}")

    shots = letterbox_screenshots()
    for name, size in shots:
        print(f"  screenshot     -> {SHOTS_OUT.relative_to(REPO)}/{name}  {size}")
    print(f"done — {len(shots)} screenshots at 2:1")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Puts a caption above each App Store picture: python3 render.py <shots> <out>.

<shots> is the artifact of store-shots.yml (1-dog.png ... 8-board.png). Each screen is
scaled to fit and nothing on it is changed. The result is 1320 x 2868, PNG without alpha,
as App Store Connect asks for a 6.9" iPhone. Needs ffmpeg and a headless Chrome (CHROME).
"""
import glob
import html
import os
import pathlib
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

W, H = 1320, 2868
SCREEN_W = 1050  # 2281 high: the whole screen shows, with 500 left for the caption
FONTS = pathlib.Path(__file__).resolve().parents[2] / "app/assets/google_fonts"

# In the order of the store page. The first three show in search results.
SHOTS = [
    ("1-dog", "A page for every street dog"),
    ("3-map", "See who lives near you"),
    ("2-pick", "Pick the dog you see"),
    ("4-add", "Two photos and a name"),
    ("5-walk", "Plan a walk past them"),
    ("6-advice", "Know how to say hello"),
    ("7-comments", "Leave a note for the next person"),
    ("8-board", "Points for dogs you meet"),
]

PAGE = """<!doctype html><meta charset="utf-8"><style>
@font-face {{ font-family: Caption; src: url("{font}"); }}
* {{ margin: 0; box-sizing: border-box; }}
body {{ width: {w}px; height: {h}px; overflow: hidden; position: relative;
  background-color: #EDF0E4;
  background-image: linear-gradient(#D7DCCB 3px, transparent 3px),
    linear-gradient(90deg, #D7DCCB 3px, transparent 3px);
  background-size: 66px 66px; }}
h1 {{ position: absolute; top: 0; left: 70px; right: 70px; height: 470px;
  display: flex; flex-direction: column; justify-content: center; align-items: center;
  font: 400 158px/1 Caption; letter-spacing: -1px; color: #1E2944;
  text-align: center; text-wrap: balance; }}
h1 svg {{ display: block; margin-top: 14px; }}
.page {{ position: absolute; top: 500px; left: {left}px; width: {sw}px; }}
.page img {{ display: block; width: 100%; border-radius: 96px; border: 5px solid #1E2944; }}
.tape {{ position: absolute; top: -46px; left: 50%; width: 270px; height: 66px;
  transform: translateX(-50%) rotate({tilt}deg); background: #F5C542; opacity: .82; }}
</style><h1><span>{caption}</span>
<svg width="430" height="26" viewBox="0 0 430 26" fill="none" stroke="#1E2944"
 stroke-width="5" stroke-linecap="round"><path d="M6 15 C 90 6, 210 20, 424 9"/>
 <path d="M30 21 C 150 13, 270 23, 392 17" stroke-width="3" opacity=".6"/></svg></h1>
<div class="page"><img src="{shot}"><div class="tape"></div></div>"""


def chrome():
    found = os.environ.get("CHROME") or next(iter(sorted(glob.glob(os.path.expanduser(
        "~/.cache/ms-playwright/chromium_headless_shell-*/*/chrome-headless-shell")))), None)
    if not found:
        sys.exit("no headless Chrome: set CHROME to one")
    return found


def main(shots, out):
    shots, out = pathlib.Path(shots).resolve(), pathlib.Path(out).resolve()
    missing = [n for n, _ in SHOTS if not (shots / f"{n}.png").exists()]
    if missing:
        sys.exit(f"not in {shots}: {', '.join(missing)}")
    out.mkdir(parents=True, exist_ok=True)
    browser = chrome()
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        tmp = pathlib.Path(tmp)

        def one(job):
            i, (name, caption) = job
            page, raw = tmp / f"{name}.html", tmp / f"{name}.png"
            page.write_text(PAGE.format(
                font=(FONTS / "InstrumentSerif-Regular.ttf").as_uri(), w=W, h=H,
                left=(W - SCREEN_W) // 2, sw=SCREEN_W, tilt=(-2, 1.5)[i % 2],
                caption=html.escape(caption), shot=(shots / f"{name}.png").as_uri()))
            subprocess.run([browser, "--no-sandbox", "--disable-gpu", "--hide-scrollbars",
                            "--allow-file-access-from-files", f"--window-size={W},{H}",
                            "--virtual-time-budget=3000", f"--screenshot={raw}", page.as_uri()],
                           check=True, capture_output=True, timeout=120)
            final = out / f"{i}-{name.split('-', 1)[1]}.png"
            subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", raw, "-pix_fmt", "rgb24", final],
                           check=True)
            return final

        with ThreadPoolExecutor(2) as pool:  # two browsers at a time: this runs on a Raspberry Pi
            for final in pool.map(one, enumerate(SHOTS, 1)):
                print(final)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])

#!/usr/bin/env python3
"""Draw the Anagnost logo and write every size the project uses.

The mark: a capital A, the same letter in Latin and in Greek, cut thick and
thin as the app's titles are, with a voice where its crossbar would be. Ink on
paper, the voice in ochre: the colours of the app's own theme by day. Flat, two
colours plus one accent, so it holds up at 48 px on a launcher.

    python tools/brand/make_logo.py          # from the repo root

Writes the in-app mark, the README icon, the Android adaptive icon layers
(foreground, monochrome for themed icons, background colour) and the legacy
square and round launcher icons. Needs Pillow.
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "app/android_overlay/app/src/main/res"

PAPER = (233, 220, 203, 255)   # the ground
INK = (20, 23, 15, 255)        # the letter on it
OCHRE = (158, 107, 35, 255)    # the voice
CLEAR = (0, 0, 0, 0)

SS = 4  # supersampling factor


def _mark(size: int, scale: float, page: tuple, spine: tuple) -> Image.Image:
    """The mark on a transparent square of [size] px: the letter in [page],
    the voice in [spine]. [scale] is the mark's size relative to the 1024
    design grid it was drawn on."""
    n = size * SS
    im = Image.new("RGBA", (n, n), CLEAR)
    d = ImageDraw.Draw(im)
    k = n / 1024 * scale * 0.92
    # Design-grid centre of the mark, moved to the canvas centre.
    cx, cy = 526, 513

    def p(x, y):
        return ((x - cx) * k + n / 2, (y - cy) * k + n / 2)

    def pill(x0, y0, x1, y1, fill):
        a, b = p(x0, y0), p(x1, y1)
        r = min(b[0] - a[0], b[1] - a[1]) / 2
        d.rounded_rectangle([a[0], a[1], b[0], b[1]], radius=r, fill=fill)

    # The letter: a thin stroke, a thick one, and their feet.
    for shape in LETTER:
        d.polygon([p(x, y) for x, y in shape], fill=page)
    for x0, x1 in FEET:
        pill(x0, 750, x1, 794, page)

    # The voice, inside it.
    for x, h in VOICE:
        pill(x - 22, 636 - h / 2, x + 22, 636 + h / 2, spine)
    return im.resize((size, size), Image.LANCZOS)


# The mark on its grid. lib/brand.dart draws the same one, at half the size.
LETTER = (
    ((474, 252), (505, 320), (302, 772), (252, 772)),
    ((446, 232), (570, 232), (824, 772), (694, 772)),
)
FEET = ((180, 374), (630, 872))
VOICE = ((424, 104), (490, 206), (556, 132))


def _squircle(size: int, radius: float, color) -> Image.Image:
    n = size * SS
    im = Image.new("RGBA", (n, n), CLEAR)
    ImageDraw.Draw(im).rounded_rectangle([0, 0, n - 1, n - 1], radius=radius * n, fill=color)
    return im.resize((size, size), Image.LANCZOS)


def _circle(size: int, color) -> Image.Image:
    n = size * SS
    im = Image.new("RGBA", (n, n), CLEAR)
    ImageDraw.Draw(im).ellipse([0, 0, n - 1, n - 1], fill=color)
    return im.resize((size, size), Image.LANCZOS)


def icon(size: int, *, round_: bool = False, scale: float = 1.08) -> Image.Image:
    """The full icon: mark on the paper tile."""
    tile = _circle(size, PAPER) if round_ else _squircle(size, 0.225, PAPER)
    tile.alpha_composite(_mark(size, scale, INK, OCHRE))
    return tile


def main() -> None:
    brand = ROOT / "app/assets/brand"
    brand.mkdir(parents=True, exist_ok=True)
    icon(1024).save(brand / "icon.png")          # README and stores
    icon(512).save(brand / "logo.png")           # in-app BrandMark

    # Adaptive icon: 108 dp canvas, the launcher masks to roughly the inner
    # 66 dp, so the mark sits inside that safe circle.
    for folder, px in (("drawable", 324), ("drawable-xxxhdpi", 432)):
        out = RES / folder
        out.mkdir(parents=True, exist_ok=True)
        _mark(px, 0.74, INK, OCHRE).save(out / "ic_launcher_foreground.png")
        # Themed icons (Android 13+) tint this single-colour layer.
        _mark(px, 0.74, (255, 255, 255, 255), (255, 255, 255, 255)).save(
            out / "ic_launcher_monochrome.png"
        )

    for folder, px in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        out = RES / f"mipmap-{folder}"
        out.mkdir(parents=True, exist_ok=True)
        icon(px).save(out / "ic_launcher.png")
        icon(px, round_=True, scale=0.90).save(out / "ic_launcher_round.png")

    hexcol = "#{:02X}{:02X}{:02X}".format(*PAPER[:3])
    (RES / "values/ic_launcher_colors.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        f'    <color name="ic_launcher_background">{hexcol}</color>\n</resources>\n',
        encoding="utf-8",
    )
    adaptive = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background" />\n'
        '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
        '    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />\n'
        "</adaptive-icon>\n"
    )
    for name in ("ic_launcher.xml", "ic_launcher_round.xml"):
        (RES / "mipmap-anydpi-v26" / name).write_text(adaptive, encoding="utf-8")
    print("logo written")


if __name__ == "__main__":
    main()

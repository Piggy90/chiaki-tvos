#!/usr/bin/env python3
"""Maakt tvOS/Assets.xcassets/"App Icon & Top Shelf Image.brandassets" uit het iOS-icoon.

tvOS wil geen vierkant icoon maar een liggende "image stack" met minstens twee lagen
(parallax als je erop focust), plus Top Shelf-banners. Bron: Shared/.../ios-1024.png.

  achter: blauwe achtergrond (bijgesneden uit het bronbeeld, zonder controller)
  voor:   de controller met ring, vrijgesteld op transparant

Vereist Pillow. Uitvoeren vanuit de repo-root:  python3 scripts/make-tvos-icons.py
"""
import json
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "Shared/Assets.xcassets/AppIcon.appiconset/ios-1024.png"
OUT = ROOT / "tvOS/Assets.xcassets/App Icon & Top Shelf Image.brandassets"
INFO = {"author": "xcode", "version": 1}

src = Image.open(SRC).convert("RGB")
W, H = src.size


def background(size):
    """Verloop van linksboven- naar rechtsonderkleur van het bronbeeld (zonder controller)."""
    w, h = size
    tl = src.getpixel((8, 8))
    br = src.getpixel((W - 8, H - 8))
    grad = Image.new("RGB", (w, h))
    px = grad.load()
    for y in range(h):
        for x in range(w):
            t = (x / max(w - 1, 1) + y / max(h - 1, 1)) / 2
            px[x, y] = tuple(int(tl[i] + (br[i] - tl[i]) * t) for i in range(3))
    return grad


def foreground():
    """Controller + ring vrijstellen: alles wat duidelijk lichter is dan de achtergrond."""
    bg = background((W, H))
    diff = ImageChops.difference(src, bg).convert("L")
    mask = diff.point(lambda v: 0 if v < 28 else min(255, (v - 28) * 3)).filter(ImageFilter.GaussianBlur(1.2))
    fg = src.copy()
    fg.putalpha(mask)
    return fg


FG = foreground()


def icon_layers(size, zoom=1.0):
    """Achter- en voorlaag in liggend formaat; motief gecentreerd, op hoogte geschaald."""
    w, h = size
    back = background(size)
    side = int(h * 1.25 * zoom)
    fg = FG.resize((side, side), Image.LANCZOS)
    front = Image.new("RGBA", size, (0, 0, 0, 0))
    front.alpha_composite(fg, ((w - side) // 2, (h - side) // 2))
    return back, front


def top_shelf(size):
    w, h = size
    img = background(size).convert("RGBA")
    side = int(h * 1.1)
    img.alpha_composite(FG.resize((side, side), Image.LANCZOS), ((w - side) // 2, (h - side) // 2))
    return img.convert("RGB")


def write_json(path, data):
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps(data, indent=2) + "\n")


def imagestack(name, sizes):
    """sizes: {scale: (w, h)}"""
    stack = OUT / f"{name}.imagestack"
    layers = {}
    for scale, size in sizes.items():
        back, front = icon_layers(size)
        layers.setdefault("Front", []).append((scale, front))
        layers.setdefault("Back", []).append((scale, back))
    for lname in ("Front", "Back"):
        iset = stack / f"{lname}.imagestacklayer" / "Content.imageset"
        images = []
        for scale, im in layers[lname]:
            fn = f"{lname.lower()}@{scale}.png"
            im.save(iset / fn) if iset.exists() else (iset.mkdir(parents=True), im.save(iset / fn))
            images.append({"filename": fn, "idiom": "tv", "scale": scale})
        write_json(iset, {"images": images, "info": INFO})
        write_json(stack / f"{lname}.imagestacklayer", {"info": INFO})
    write_json(stack, {"info": INFO, "layers": [{"filename": "Front.imagestacklayer"}, {"filename": "Back.imagestacklayer"}]})


def imageset(name, sizes):
    iset = OUT / f"{name}.imageset"
    iset.mkdir(parents=True, exist_ok=True)
    images = []
    for scale, size in sizes.items():
        fn = f"{name.lower().replace(' ', '-')}@{scale}.png"
        top_shelf(size).save(iset / fn)
        images.append({"filename": fn, "idiom": "tv", "scale": scale})
    write_json(iset, {"images": images, "info": INFO})


imagestack("App Icon", {"1x": (400, 240), "2x": (800, 480)})
imagestack("App Icon - App Store", {"1x": (1280, 768)})
imageset("Top Shelf Image", {"1x": (1920, 720), "2x": (3840, 1440)})
imageset("Top Shelf Image Wide", {"1x": (2320, 720), "2x": (4640, 1440)})

write_json(OUT, {
    "assets": [
        {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
        {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
        {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
        {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
    ],
    "info": INFO,
})
write_json(OUT.parent, {"info": INFO})
print("klaar:", OUT)

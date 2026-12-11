# Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).
#
# Recolours a theme or icon set from one accent to another, in place:
#
#     python3 recolour.py DIRECTORY FROM TO      (colours as #rrggbb)
#
# Every colour of FROM's hue (within HUE_SPAN, and saturated enough to be a
# tint of it rather than a grey) is moved to TO's hue, its saturation and
# brightness scaled as TO's are to FROM's: so FROM becomes TO, and its darker
# and lighter shades, and the anti-aliased edges of anything drawn in it,
# become TO's. In text files (CSS, SVG, gtkrc, themerc, XPM): #rrggbb, #rgb
# and rgb()/rgba() colours. In PNGs: each pixel, its alpha kept.
#
# For the Xfce layer (layers/xfce/setup.sh): Kali's orange theme and icons
# (Flat-Remix's orange, #fd7d00) in Ubuntu's orange, #E95420.

import colorsys
import os
import re
import sys

from PIL import Image

# How far from FROM's hue a colour may be (as a fraction of the colour wheel)
# and still be a shade of it: Flat-Remix's yellow (#ffc730) is 0.038 away
# from its orange, and must stay yellow.
HUE_SPAN = 0.025
MIN_SATURATION = 0.3
MIN_VALUE = 0.12

TEXT_SUFFIXES = (".css", ".svg", ".xml", ".rc", ".xpm", "gtkrc", "themerc")


def hsv(rgb):
    return colorsys.rgb_to_hsv(*(c / 255 for c in rgb))


def parse(colour):
    colour = colour.lstrip("#")
    return tuple(int(colour[i:i + 2], 16) for i in (0, 2, 4))


class Recolour:
    def __init__(self, source, target):
        self.sh, self.ss, self.sv = hsv(parse(source))
        th, ts, tv = hsv(parse(target))
        self.dh = th - self.sh
        self.fs = ts / self.ss
        self.fv = tv / self.sv
        self.cache = {}

    def __call__(self, rgb):
        if rgb in self.cache:
            return self.cache[rgb]
        h, s, v = hsv(rgb)
        result = rgb
        distance = min(abs(h - self.sh), 1 - abs(h - self.sh))
        if distance <= HUE_SPAN and s >= MIN_SATURATION and v >= MIN_VALUE:
            r, g, b = colorsys.hsv_to_rgb((h + self.dh) % 1, min(1.0, s * self.fs), min(1.0, v * self.fv))
            result = (round(r * 255), round(g * 255), round(b * 255))
        self.cache[rgb] = result
        return result


HEX6 = re.compile(r"#([0-9a-fA-F]{6})\b")
HEX3 = re.compile(r"#([0-9a-fA-F]{3})\b")
RGB = re.compile(r"rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})")


def recolour_text(text, recolour):
    def hex6(match):
        new = recolour(parse(match.group(1)))
        return "#%02x%02x%02x" % new if new != parse(match.group(1)) else match.group(0)

    def hex3(match):
        short = match.group(1)
        rgb = tuple(int(c * 2, 16) for c in short)
        new = recolour(rgb)
        return "#%02x%02x%02x" % new if new != rgb else match.group(0)

    def rgb(match):
        old = tuple(int(match.group(i)) for i in (1, 2, 3))
        new = recolour(old)
        if new == old:
            return match.group(0)
        start = match.group(0)[:match.group(0).index("(") + 1]
        return "%s%d, %d, %d" % (start, *new)

    return RGB.sub(rgb, HEX3.sub(hex3, HEX6.sub(hex6, text)))


def recolour_png(path, recolour):
    image = Image.open(path)
    mode = image.mode
    rgba = image.convert("RGBA")
    pixels = rgba.load()
    changed = False
    for y in range(rgba.height):
        for x in range(rgba.width):
            r, g, b, a = pixels[x, y]
            if a == 0:
                continue
            new = recolour((r, g, b))
            if new != (r, g, b):
                pixels[x, y] = (*new, a)
                changed = True
    if changed:
        (rgba if mode == "RGBA" else rgba.convert(mode)).save(path)
    return changed


def main():
    directory, source, target = sys.argv[1:4]
    recolour = Recolour(source, target)
    texts = images = 0
    for root, _, files in os.walk(directory):
        for name in files:
            path = os.path.join(root, name)
            if os.path.islink(path):
                continue
            if name.endswith(".png"):
                images += recolour_png(path, recolour)
            elif name.endswith(TEXT_SUFFIXES):
                with open(path, encoding="utf-8", errors="surrogateescape") as f:
                    text = f.read()
                new = recolour_text(text, recolour)
                if new != text:
                    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
                        f.write(new)
                    texts += 1
    print("recoloured %s: %d files, %d images" % (directory, texts, images))


if __name__ == "__main__":
    main()

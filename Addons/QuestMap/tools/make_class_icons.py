#!/usr/bin/env python3
"""Cuts the WotLK class icons out of a JiberishIcons class sheet. Needs Pillow.

    python make_class_icons.py path/to/Media/Class/fabledclass.tga
"""

import sys
from pathlib import Path

from PIL import Image

OUT = Path(__file__).resolve().parent.parent / "textures" / "classes"
SIZE = 64
CELL = 0.125          # a cell's share of the sheet's width and height
# JiberishIcons' own layout (Core/API.lua): class -> column, row.
CELLS = {"warrior": (0, 0), "mage": (1, 0), "rogue": (2, 0), "druid": (3, 0),
         "hunter": (0, 1), "shaman": (1, 1), "priest": (2, 1), "warlock": (3, 1),
         "paladin": (0, 2), "deathknight": (1, 2)}


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    sheet = Image.open(sys.argv[1]).convert("RGBA")
    step_x, step_y = sheet.width * CELL, sheet.height * CELL
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (column, row) in CELLS.items():
        box = (round(column * step_x), round(row * step_y), round((column + 1) * step_x), round((row + 1) * step_y))
        # Premultiplied while shrinking, so the clear pixels' colour doesn't fringe the edges.
        icon = sheet.crop(box).convert("RGBa").resize((SIZE, SIZE), Image.LANCZOS).convert("RGBA")
        icon.save(OUT / f"{name}.tga", compression=None)
        print(f"{name}.tga")


if __name__ == "__main__":
    main()

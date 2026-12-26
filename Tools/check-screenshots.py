# SPDX-License-Identifier: GPL-2.0-or-later
"""Catch missing appearance pairs and offscreen renders. Review the actual shadows by eye."""

from pathlib import Path
from struct import unpack

root = Path("docs/screenshots")
views = {
    "transfers": (1140, 774),
    "transfers-narrow": (770, 700),
    "automation": (960, 700),
    "connection": (720, 664),
    "remote-viewer": (440, 750),
    "menu-bar": (300, 300),
    "live-activity": (312, 150),
}
readme = Path("README.md").read_text(encoding="utf-8")


def dimensions(path):
    with path.open("rb") as image:
        header = image.read(26)
    if not header.startswith(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR") or header[25] != 6:
        raise SystemExit(f"{path} needs an RGBA PNG")
    return unpack(">II", header[16:24])


for name, (width, height) in views.items():
    light, dark = [root / f"{name}-{mode}.png" for mode in ("light", "dark")]
    if str(light) not in readme or str(dark) not in readme:
        raise SystemExit(f"Include both {name} appearances in README.md")
    w, h = dimensions(light)
    if dimensions(dark) != (w, h) or w <= 2 * width or h <= 2 * height:
        raise SystemExit(f"Expected matching 2× windows with room for the native shadow for {name}")
    if light.read_bytes() == dark.read_bytes():
        raise SystemExit(f"Identical {name} appearances")
    print(f"{name} pair {w} × {h}")

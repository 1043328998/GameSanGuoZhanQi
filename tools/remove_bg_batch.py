# -*- coding: utf-8 -*-
"""Batch-cut baked backgrounds from square 32x32 icons (edge flood fill).

For each PNG: take the median corner color as background reference, flood-fill
transparent from all edge pixels within tolerance (protects same-colored areas
inside the icon), feather the cut boundary, save back as RGBA.
Originals are backed up to _backup/<same relative path>.png before overwrite.
"""
import shutil
import sys
from collections import deque
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
BACKUP = ROOT / "_backup"

FLOOD_TOL = 20      # max channel distance from a bg reference color (flat pixel-art colors)
FEATHER = 2         # px band next to the cut where alpha is ramped 128->0

# (category, name) — the 15 opaque icons found 2026-11-08
TARGETS = [
    ("talents", "iron-body"), ("talents", "sharp-blade"),
    ("skills", "holy-light"), ("skills", "shadow-step"),
    ("buffs", "poison"), ("buffs", "atk-up"),
    ("skills", "curse_blade"), ("skills", "fireball"), ("skills", "heal"),
    ("skills", "meditation"), ("skills", "power_strike"), ("skills", "shadow_burst"),
    ("skills", "thunder_strike"), ("skills", "toughness"), ("skills", "whirlwind"),
]


def bg_refs(im: Image.Image):
    """Two background references: the 1px border ring color (corners) and the
    dominant tile fill color (whole-image mode). Icons are drawn as
    ring + flat tile + symbol; both flat colors must be floodable."""
    px = im.load()
    w, h = im.size
    corners = [px[0, 0], px[w - 1, 0], px[0, h - 1], px[w - 1, h - 1]]
    ring = tuple(sorted(c)[len(c) // 2] for c in zip(*corners))[:3]
    hist = im.convert("RGB").histogram()
    chans = [hist[0:256], hist[256:512], hist[512:768]]
    tile = tuple(max(range(256), key=lambda i, ch=ch: ch[i]) for ch in chans)
    return [ring, tile]


def cut(path: Path) -> bool:
    im = Image.open(path).convert("RGBA")
    w, h = im.size
    px = im.load()
    refs = bg_refs(im)

    def is_bg(p) -> bool:
        return any(
            max(abs(p[0] - r[0]), abs(p[1] - r[1]), abs(p[2] - r[2])) <= FLOOD_TOL
            for r in refs
        )

    # 1) flood fill of background-connected area from all border pixels
    removed = [[False] * h for _ in range(w)]
    q = deque()
    for x in range(w):
        for y in (0, h - 1):
            if is_bg(px[x, y]) and not removed[x][y]:
                removed[x][y] = True
                q.append((x, y))
    for y in range(h):
        for x in (0, w - 1):
            if is_bg(px[x, y]) and not removed[x][y]:
                removed[x][y] = True
                q.append((x, y))
    while q:
        x, y = q.popleft()
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < w and 0 <= ny < h and not removed[nx][ny] and is_bg(px[nx, ny]):
                removed[nx][ny] = True
                q.append((nx, ny))

    # 2) apply alpha: 0 on removed, feather the boundary band
    for x in range(w):
        for y in range(h):
            if removed[x][y]:
                px[x, y] = (px[x, y][0], px[x, y][1], px[x, y][2], 0)
    for _ in range(FEATHER):
        boundary = []
        for x in range(w):
            for y in range(h):
                if px[x, y][3] == 255:
                    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        nx, ny = x + dx, y + dy
                        if 0 <= nx < w and 0 <= ny < h and px[nx, ny][3] == 0:
                            boundary.append((x, y))
                            break
        if not boundary:
            break
        for x, y in boundary:
            r, g, b, a = px[x, y]
            px[x, y] = (r, g, b, max(0, a - 128))

    # 3) drop fully-transparent leftovers whose RGB is bg (clean premultiply look)
    lo, hi = im.getchannel("A").getextrema()
    if lo == 255:
        print(f"  !! {path.name}: no transparent pixel produced, refs={refs}, SKIPPED overwrite")
        return False
    backup = BACKUP / path.relative_to(ROOT)
    backup.parent.mkdir(parents=True, exist_ok=True)
    if not backup.exists():
        shutil.copy2(path, backup)
    im.save(path)
    print(f"  ok {path.relative_to(ROOT)}  refs={refs}  alpha {lo}-{hi}")
    return True


def main() -> int:
    done = 0
    for cat, name in TARGETS:
        p = ROOT / "assets" / "icons" / cat / f"{name}.png"
        if not p.exists():
            print(f"  !! missing {p}")
            continue
        if cut(p):
            done += 1
    print(f"done: {done}/{len(TARGETS)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

# -*- coding: utf-8 -*-
"""占位像素图生成器（Stage 2.5）：为每个职业生成四向 32×32 单位占位图 + 3 张地形占位图。

用法（在项目根目录或任意目录运行均可，路径以本文件位置推导）：
    python tools/make_placeholder_art.py

输出（重复运行覆盖）：
    assets/characters/<class_id>_down.png / _up.png / _left.png / _right.png
    assets/tiles/plain.png / obstacle.png / forest.png

设计原则：像素的"灵魂草图"——底色 = 职业主色（id 哈希取色，固定可复现），
朝向用"头部双眼位置 + 躯干朝向三角"区分，一看便知面向。
"""
import colorsys
import hashlib
import json
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent          # 项目根（tools/ 的上一级）
CLASSES_JSON = ROOT / "data" / "classes.json"
CHAR_DIR = ROOT / "assets" / "characters"
TILE_DIR = ROOT / "assets" / "tiles"
PX = 32                                                # 像素基准 32×32


def class_color(class_id: str):
    """职业主色：id 的 md5 哈希取色相（HSV: S=0.45, V=0.72），每职业固定可复现。"""
    h = int(hashlib.md5(class_id.encode("utf-8")).hexdigest(), 16) % 360
    r, g, b = colorsys.hsv_to_rgb(h / 360.0, 0.45, 0.72)
    return int(r * 255), int(g * 255), int(b * 255)


def shade(rgb, factor):
    """颜色明暗调整（factor<1 变暗，>1 变亮），钳制 0-255。"""
    return tuple(max(0, min(255, int(c * factor))) for c in rgb)


def draw_character(class_id: str, facing: str, path: Path):
    """画一张 32×32 四向单位占位图：头 + 躯干 + 朝向标记（双眼 + 躯干三角）。"""
    base = class_color(class_id)
    dark = shade(base, 0.55)
    light = shade(base, 1.25)
    img = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    # 躯干（x9-22, y13-27）+ 1px 深色描边
    d.rectangle([9, 13, 22, 27], fill=base, outline=dark)
    # 头部（x12-19, y5-12）
    d.rectangle([12, 5, 19, 12], fill=light, outline=dark)
    # 双眼：位置随朝向移动（down=头下部, up=头上部, left/right=头侧边）
    eye = dark
    if facing == "down":
        d.point([(13, 9), (18, 9)], fill=eye)
        d.point([(13, 10), (18, 10)], fill=eye)
    elif facing == "up":
        d.point([(13, 6), (18, 6)], fill=eye)
        d.point([(13, 7), (18, 7)], fill=eye)
    elif facing == "left":
        d.point([(12, 7), (12, 9)], fill=eye)
    else:  # right
        d.point([(19, 7), (19, 9)], fill=eye)
    # 躯干朝向三角（4px 高的小箭头，指向 facing 方向，一眼可辨）
    cy = 20  # 躯干纵向中点
    if facing == "down":
        d.point([(15, cy + 3), (16, cy + 3)], fill=dark)
        d.point([(14, cy + 4), (15, cy + 4), (16, cy + 4), (17, cy + 4)], fill=dark)
    elif facing == "up":
        d.point([(14, cy - 4), (15, cy - 4), (16, cy - 4), (17, cy - 4)], fill=dark)
        d.point([(15, cy - 3), (16, cy - 3)], fill=dark)
    elif facing == "left":
        d.point([(10, cy - 1), (10, cy), (10, cy + 1)], fill=dark)
        d.point([(11, cy)], fill=dark)
    else:  # right
        d.point([(21, cy - 1), (21, cy), (21, cy + 1)], fill=dark)
        d.point([(20, cy)], fill=dark)

    img.save(path)


def draw_tiles():
    """地形占位图：平原浅绿、障碍深灰砖纹、森林中绿树冠点（与代码内配色常量同源）。"""
    TILE_DIR.mkdir(parents=True, exist_ok=True)

    def tile(name, base, painter):
        img = Image.new("RGBA", (PX, PX), base + (255,))
        painter(img.load())
        img.save(TILE_DIR / f"{name}.png")

    def plain(p):
        light = shade((158, 199, 120), 1.1)
        for x, y in [(4, 6), (18, 3), (27, 12), (9, 22), (24, 26), (15, 15)]:
            p[x, y] = light + (255,)

    def obstacle(p):
        dark = shade((82, 82, 89), 0.75)
        for y in (7, 15, 23):          # 砖缝横线
            for x in range(PX):
                p[x, y] = dark
        for x in (7, 15, 23):          # 竖向砖缝（隔行错位）
            for y in range(PX):
                p[x, y] = dark

    def forest(p):
        dark = shade((77, 140, 82), 0.7)
        for cx, cy in [(9, 9), (22, 8), (15, 20), (25, 23), (6, 24)]:
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    p[cx + dx, cy + dy] = dark
        trunk = (101, 67, 33)
        for y in (26, 27, 28, 29):
            p[15, y] = trunk
            p[16, y] = trunk

    tile("plain", (158, 199, 120), plain)
    tile("obstacle", (82, 82, 89), obstacle)
    tile("forest", (77, 140, 82), forest)


# 高度变体色阶叠加层（与网格程序色阶呼应）：h2 偏暖 / h3 橙棕 / h4 深岩。
# alpha 取近似百分比：h2 ~28%、h3 ~35%、h4 ~45%。
HEIGHT_TINT = {
    2: (196, 132, 82, 72),
    3: (156, 86, 44, 89),
    4: (68, 58, 52, 115),
}
ROMAN = {2: "II", 3: "III", 4: "IV"}


def _draw_roman(dr, ox, oy, numeral):
    # 5x7 像素字体（深底白字），ox/oy 为图元左上角。
    def P(dx, dy):
        dr.rectangle([ox + dx, oy + dy, ox + dx + 1, oy + dy + 1], fill=(255, 255, 255))

    def draw_i(col):
        for dy in range(7):
            P(col, dy)

    def draw_v(col0):
        P(col0, 0); P(col0 + 2, 0)
        P(col0, 1); P(col0 + 2, 1)
        P(col0, 2); P(col0 + 2, 2)
        P(col0 + 1, 3); P(col0 + 1, 4); P(col0 + 1, 5); P(col0 + 1, 6)

    cur = 0
    for ch in numeral:
        if ch == "I":
            draw_i(cur)
            cur += 2
        else:  # V
            draw_v(cur)
            cur += 4


def make_height_variants():
    """高度变体：复用基础地貌图，叠高度色阶半透明层 + 右上角罗马数字角标。"""
    made = []
    for name in ("plain", "obstacle", "forest"):
        for h in (2, 3, 4):
            base = Image.open(TILE_DIR / f"{name}.png").convert("RGBA")
            base.alpha_composite(Image.new("RGBA", base.size, HEIGHT_TINT[h]))
            dr = ImageDraw.Draw(base)
            dr.rectangle([PX - 8, 1, PX - 2, 9], fill=(30, 32, 38))  # 数字底
            _draw_roman(dr, PX - 7, 2, ROMAN[h])
            out = TILE_DIR / f"{name}_{h}.png"
            base.convert("RGB").save(out)
            made.append(out)
    return made


def main():
    classes = json.loads(CLASSES_JSON.read_text(encoding="utf-8"))
    CHAR_DIR.mkdir(parents=True, exist_ok=True)
    count = 0
    for c in classes:
        cid = c["id"]
        for facing in ("down", "up", "left", "right"):
            draw_character(cid, facing, CHAR_DIR / f"{cid}_{facing}.png")
            count += 1
    draw_tiles()
    variants = make_height_variants()
    print(f"已生成 {count} 张单位占位图 → {CHAR_DIR}")
    print(f"已生成 3 张地形占位图 → {TILE_DIR}")
    print(f"已生成 {len(variants)} 张高度变体图（3 地貌 x h2~h4）→ {TILE_DIR}")


if __name__ == "__main__":
    main()

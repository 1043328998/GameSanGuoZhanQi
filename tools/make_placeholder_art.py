# -*- coding: utf-8 -*-
"""占位像素图生成器（Stage 2.5）：为每个职业生成四向 32×32 单位占位图 + 3 张地形占位图。
2026-10-31 扩展：底部抽屉图标占位图（--icons 只跑图标段；默认全量含图标）。

用法（在项目根目录或任意目录运行均可，路径以本文件位置推导）：
    python tools/make_placeholder_art.py            # 全量：单位 + 地形 + 高度变体 + 图标
    python tools/make_placeholder_art.py --icons    # 只生成图标（改技能/buff 表后快速刷新）
    python tools/make_placeholder_art.py --anim     # 只生成伪序列帧（批次③：6 动作 × 4 方向/职业）
    python tools/make_placeholder_art.py --normals  # 只补平法线图（HD2D M2：占位图配平法线，零 PIL 依赖）

--normals 模式：为 characters/tiles 下现有占位图按 HD2D 命名契约补平法线图
（assets/normals/<类别>/..._normal.png），纯标准库实现，不需要 PIL。
PIL 缺失时其他模式会在用时报错提示，但 --normals 仍可用。

输出（重复运行覆盖）：
    assets/characters/<class_id>_down.png / _up.png / _left.png / _right.png
    assets/characters/<class_id>/<action>_<dir>.png   # 伪动作条带（--anim；真美术同路径替换即接管）
    assets/tiles/plain.png / obstacle.png / forest.png（+ 高度变体 *_2/3/4）
    assets/icons/skills/<skill_id>.png   （主动+被动，琥珀边框）
    assets/icons/buffs/<buff_id>.png       （增益绿框 / 减益红框，按 buffs.json "debuff"）
    assets/icons/stats/<atk|def|technique|move|range>.png

设计原则：像素的"灵魂草图"——底色 = id 哈希取色（固定可复现），
朝向用"头部双眼位置 + 躯干朝向三角"区分，一看便知面向。
图标段：底色与 icon_db.placeholder_color 同哈希同口径（FNV-1a），图形为无字体依赖的
分类象形符（属性五枚各一形；技能四角星；buff 上/下箭头），正式美术即插即用替换。
"""
import colorsys
import hashlib
import json
import struct
import sys
from pathlib import Path

try:
    from PIL import Image, ImageDraw
    _PIL_OK = True
except ImportError:  # --normals 模式零 PIL 依赖；其他模式用时才报错
    Image = ImageDraw = None
    _PIL_OK = False

sys.path.insert(0, str(Path(__file__).resolve().parent))
from hd2d_contract import normal_path_for, res_to_path, ROOT
from flat_normal import write_flat_normal_png

ROOT = Path(__file__).resolve().parent.parent          # 项目根（tools/ 的上一级）
CLASSES_JSON = ROOT / "data" / "classes.json"
# 2026-11-14 能力仓库化：skills/buffs 从 data/ 迁到 ability-db/。
# 老路径优先（保留历史行为），缺失时回退新路径；回退模式下只补缺、不覆盖已落盘的正式图。
LEGACY_SKILLS_JSON = ROOT / "data" / "skills.json"
LEGACY_BUFFS_JSON = ROOT / "data" / "buffs.json"
SKILLS_FROM_ABILITY_DB = not LEGACY_SKILLS_JSON.exists()
BUFFS_FROM_ABILITY_DB = not LEGACY_BUFFS_JSON.exists()
SKILLS_JSON = ROOT / "ability-db" / "skills.json" if SKILLS_FROM_ABILITY_DB else LEGACY_SKILLS_JSON
BUFFS_JSON = ROOT / "ability-db" / "buffs.json" if BUFFS_FROM_ABILITY_DB else LEGACY_BUFFS_JSON
CHAR_DIR = ROOT / "assets" / "characters"
TILE_DIR = ROOT / "assets" / "tiles"
ICON_DIR = ROOT / "assets" / "icons"
PX = 32                                                # 像素基准 32×32


def class_color(class_id: str):
    """职业主色：id 的 md5 哈希取色相（HSV: S=0.45, V=0.72），每职业固定可复现。"""
    h = int(hashlib.md5(class_id.encode("utf-8")).hexdigest(), 16) % 360
    r, g, b = colorsys.hsv_to_rgb(h / 360.0, 0.45, 0.72)
    return int(r * 255), int(g * 255), int(b * 255)


def shade(rgb, factor):
    """颜色明暗调整（factor<1 变暗，>1 变亮），钳制 0-255。"""
    return tuple(max(0, min(255, int(c * factor))) for c in rgb)


def _paint_character(d, class_id, facing):
    """在 32×32 画布上绘制单位本体：头 + 躯干 + 朝向标记（双眼 + 躯干三角）。"""
    base = class_color(class_id)
    dark = shade(base, 0.55)
    light = shade(base, 1.25)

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


def draw_character(class_id: str, facing: str, path: Path):
    """画一张 32×32 四向单位占位图（静态贴图，_paint_character 的薄包装）。"""
    img = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
    _paint_character(ImageDraw.Draw(img), class_id, facing)
    img.save(path)


# ---- 伪序列帧（批次③）：动画管线调通用的占位动作条带 ----
# 输出 assets/characters/<class_id>/<action>_<facing>.png（横向条带，方形帧）
# 动作集与运行时约定一致：idle/move/attack/cast/hit/death；真美术按同路径同名替换即接管
ANIM_ACTIONS = ("idle", "move", "attack", "cast", "hit", "death")

# 各动作逐帧变换：返回第 k 帧的 (dx, dy) 像素位移与效果参数
def _anim_frame_transform(action: str, facing: str, k: int):
    """位移量（沿/垂直朝向）与效果参数（('darken', alpha) 渐黑 / int 光环半径 / None），伪演出语义：
    idle=呼吸浮动, move=朝向前冲步, attack=朝向突刺, cast=上浮+光环扩张, hit=垂直抖动, death=下沉+渐黑。"""
    fwd = {"down": (0, 1), "up": (0, -1), "left": (-1, 0), "right": (1, 0)}[facing]
    perp = (-fwd[1], fwd[0])
    if action == "idle":
        return 0, -1 if k % 2 else 0, None
    if action == "move":
        s = [0, 2, 1, 0][k % 4]
        return fwd[0] * s, fwd[1] * s - (1 if s else 0), None
    if action == "attack":
        s = [0, 3, 1][k % 3]
        return fwd[0] * s, fwd[1] * s, None
    if action == "cast":
        return 0, -k, [3, 6, 9, 11][k % 4]  # 光环半径随帧扩张
    if action == "hit":
        s = [-2, 2][k % 2]
        return perp[0] * s, perp[1] * s, None
    # death：下沉 + 渐黑（alpha 0→200）
    return 0, k, ("darken", int(200 * k / 3))


def draw_anim_strip(class_id: str, action: str, facing: str, path: Path):
    """画一条伪动作序列帧条带：每帧 = 本体绘制 + 动作变换（位移/光环/渐黑）横向拼接。"""
    frame_counts = {"idle": 4, "move": 4, "attack": 3, "cast": 4, "hit": 2, "death": 4}
    n = frame_counts[action]
    strip = Image.new("RGBA", (PX * n, PX), (0, 0, 0, 0))
    for k in range(n):
        frame = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
        _paint_character(ImageDraw.Draw(frame), class_id, facing)
        dx, dy, fx = _anim_frame_transform(action, facing, k)
        if isinstance(fx, tuple):  # death 渐黑
            overlay = Image.new("RGBA", (PX, PX), (5, 5, 8, fx[1]))
            frame = Image.alpha_composite(frame, overlay)
        elif isinstance(fx, int):  # cast 光环：圆环随帧扩张
            r = fx
            ImageDraw.Draw(frame).ellipse([16 - r, 16 - r, 16 + r, 16 + r],
                                          outline=(255, 220, 120, 160))
        if dx or dy:
            shifted = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
            shifted.paste(frame, (dx, dy), frame)
            frame = shifted
        strip.paste(frame, (PX * k, 0), frame)
    path.parent.mkdir(parents=True, exist_ok=True)
    strip.save(path)


def make_anim_strips():
    """为每个职业生成 6 动作 × 4 方向伪序列帧（批次③动画管线调通用；重复运行覆盖）。"""
    classes = json.loads(CLASSES_JSON.read_text(encoding="utf-8"))
    count = 0
    for c in classes:
        cid = c["id"]
        for action in ANIM_ACTIONS:
            for facing in ("down", "up", "left", "right"):
                draw_anim_strip(cid, action, facing, CHAR_DIR / cid / f"{action}_{facing}.png")
                count += 1
    return count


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


# ---------------------------------------------------------------- 图标段（2026-10-31）
# 与 icon_db.placeholder_color 同哈希同口径（FNV-1a 简版），生成图与运行时兜底色一致；
# 语义边框同 hud.gd 常量：技能琥珀 / 增益绿 / 减益红（2px）。
ICON_BORDER = {
    "skills": (216, 158, 51),   # COLOR_SKILL 0.85,0.62,0.20
    "buff": (89, 204, 89),      # COLOR_BUFF  0.35,0.80,0.35
    "debuff": (255, 115, 102),  # COLOR_DEBUFF 1.00,0.45,0.40
}
ICON_V = {"skills": 0.58, "buffs": 0.62, "stats": 0.48}  # 各类别明度（同 GDScript）


def fnv1a_h01(text: str) -> float:
    """与 icon_db._hash01 完全相同的哈希取色（FNV-1a 简版 → [0,1)）。"""
    acc = 0x811C9DC5
    for ch in text:
        acc = ((acc ^ ord(ch)) * 0x01000193) & 0x7FFFFFFF
    return (acc % 100000) / 100000.0


def icon_color(category: str, icon_id: str):
    """图标底色：FNV-1a 哈希取色相（HSV: S=0.52，V 按类别微调），与运行时兜底色同源。"""
    h = fnv1a_h01(icon_id)
    r, g, b = colorsys.hsv_to_rgb(h, 0.52, ICON_V.get(category, 0.55))
    return int(r * 255), int(g * 255), int(b * 255)


def _stat_glyph(d: "ImageDraw.ImageDraw", stat_id: str):
    """属性象形符（深 0.12,0.09,0.04 同文字色），无字体依赖：
    atk 交叉双剑 / def 盾 / technique 四角星 / move 右箭头 / range 同心靶 /
    hp_regen 医疗十字（生命恢复）/ mp_regen 水滴（法力恢复，2026-11-28 补两恢复槽）。"""
    dark = (31, 23, 10)
    if stat_id == "atk":  # 双剑交叉（两条加粗对角线）
        for t in range(9, 23):
            d.point([(t, t), (t + 1, t)], fill=dark)
            d.point([(t, PX - 1 - t), (t + 1, PX - 1 - t)], fill=dark)
    elif stat_id == "def":  # 盾形（上宽下尖五边形）
        d.polygon([(16, 6), (25, 10), (23, 22), (16, 27), (9, 22), (7, 10)], outline=dark)
        d.line([(16, 9), (16, 24)], fill=dark)
    elif stat_id == "technique":  # 四角星（暴击/技巧）
        d.polygon([(16, 4), (19, 13), (28, 16), (19, 19), (16, 28), (13, 19), (4, 16), (13, 13)], fill=dark)
    elif stat_id == "move":  # 右箭头（移动）
        d.polygon([(6, 13), (20, 13), (20, 8), (27, 16), (20, 24), (20, 19), (6, 19)], fill=dark)
    elif stat_id == "hp_regen":  # 医疗十字（生命恢复，粗加号）
        d.rectangle([13, 7, 18, 25], fill=dark)
        d.rectangle([7, 13, 24, 18], fill=dark)
    elif stat_id == "mp_regen":  # 水滴（法力恢复：尖顶 + 圆底）
        d.polygon([(16, 6), (21, 15), (11, 15)], fill=dark)
        d.ellipse([9, 13, 23, 27], fill=dark)
    else:  # range 同心靶（射程）
        d.ellipse([8, 8, 24, 24], outline=dark)
        d.ellipse([12, 12, 20, 20], outline=dark)
        d.point([(16, 16)], fill=dark)


def _skill_glyph(d: "ImageDraw.ImageDraw"):
    """技能象形符：四角星（与技巧同形放大强调"技"）。"""
    dark = (31, 23, 10)
    d.polygon([(16, 3), (20, 12), (29, 16), (20, 20), (16, 29), (12, 20), (3, 16), (12, 12)], fill=dark)


def _buff_glyph(d: "ImageDraw.ImageDraw", is_debuff: bool):
    """buff 象形符：增益上箭头 / 减益下箭头。"""
    dark = (31, 23, 10)
    if not is_debuff:
        d.polygon([(16, 5), (24, 15), (19, 15), (19, 27), (13, 27), (13, 15), (8, 15)], fill=dark)
    else:
        d.polygon([(13, 5), (19, 5), (19, 17), (24, 17), (16, 27), (8, 17), (13, 17)], fill=dark)


def _draw_icon(category: str, icon_id: str, glyph, border_rgb, path: Path, is_debuff: bool = False):
    """画一张 32×32 图标占位图：id 哈希底色 + 2px 语义边框 + 分类象形符。"""
    img = Image.new("RGBA", (PX, PX), icon_color(category, icon_id) + (255,))
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, PX - 1, PX - 1], outline=border_rgb, width=2)
    glyph(d, is_debuff) if category == "buffs" else glyph(d)
    path.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").save(path)


def _icon_needs_png(raw: str) -> bool:
    """配置 icon 值是否需要占位 PNG：空 = 按 id 回退需要；emoji/URL/res:// 由显示端直用，不生成。"""
    t = str(raw).strip()
    if t == "":
        return True
    if t.startswith("res://") or t.startswith("http://") or t.startswith("https://"):
        return False
    return all(ord(c) <= 127 for c in t)


def make_icons():
    """图标占位图：技能（琥珀边）/ buff（绿红边）/ 属性五枚（无边框语义，图形区分）。

    能力仓库化后数据源在 ability-db/：只给「裸 id / 空 icon」的生成占位图，
    emoji / res:// 配置由 IconDB.get_configured 直显；回退模式跳过已落盘文件，防覆盖正式图。
    """
    made = []
    for s in json.loads(SKILLS_JSON.read_text(encoding="utf-8")):
        if not _icon_needs_png(s.get("icon", "")):
            continue
        out = ICON_DIR / "skills" / f"{s['id']}.png"
        if SKILLS_FROM_ABILITY_DB and out.exists():
            continue
        _draw_icon("skills", s["id"], lambda d: _skill_glyph(d), ICON_BORDER["skills"], out)
        made.append(out)
    for b in json.loads(BUFFS_JSON.read_text(encoding="utf-8")):
        if not _icon_needs_png(b.get("icon", "")):
            continue
        is_debuff = bool(b.get("debuff", False))
        out = ICON_DIR / "buffs" / f"{b['id']}.png"
        if BUFFS_FROM_ABILITY_DB and out.exists():
            continue
        border = ICON_BORDER["debuff"] if is_debuff else ICON_BORDER["buff"]
        _draw_icon("buffs", b["id"], lambda d, deb: _buff_glyph(d, deb), border, out, is_debuff)
        made.append(out)
    for sid in ("atk", "def", "technique", "move", "range", "hp_regen", "mp_regen"):
        out = ICON_DIR / "stats" / f"{sid}.png"
        _draw_icon("stats", sid, lambda d, s=sid: _stat_glyph(d, s), None, out)
        made.append(out)
    return made


def make_flat_normals(categories=("characters", "tiles")) -> int:
    """HD2D M2：给现有占位图按命名契约补平法线图（128,128,255 无起伏）。
    零 PIL 依赖：PNG/JPG 尺寸用标准库从文件头解析。已存在的法线图不覆盖
    （正式图生成的 Sobel 法线优先）。返回生成张数。"""
    def image_size(path: Path):
        data = path.read_bytes()
        if data[:8] == b"\x89PNG\r\n\x1a\n" and len(data) >= 24:
            return struct.unpack(">II", data[16:24])
        if data[:2] == b"\xff\xd8":  # JPEG：扫 SOF 段
            i = 2
            while i + 9 < len(data):
                if data[i] != 0xFF:
                    i += 1
                    continue
                marker = data[i + 1]
                if marker in (0xC0, 0xC1, 0xC2, 0xC3):
                    h, w = struct.unpack(">HH", data[i + 5:i + 9])
                    return w, h
                seg = struct.unpack(">H", data[i + 2:i + 4])[0]
                i += 2 + seg
        return None

    made = 0
    for cat in categories:
        base = ROOT / "assets" / cat
        if not base.is_dir():
            continue
        for p in sorted(base.rglob("*")):
            if not p.is_file() or p.suffix.lower() not in (".png", ".jpg", ".jpeg"):
                continue
            src = "res://" + p.relative_to(ROOT).as_posix()
            normal_res = normal_path_for(src)
            if not normal_res:
                continue
            dst = res_to_path(normal_res)
            if dst.exists():  # 正式 Sobel 法线优先，不覆盖
                continue
            size = image_size(p)
            if not size:
                continue
            write_flat_normal_png(dst, size[0], size[1])
            made += 1
    return made


def main():
    if "--normals" in sys.argv:
        made = make_flat_normals()
        print(f"已生成 {made} 张平法线图（128,128,255）→ assets/normals/")
        return
    if not _PIL_OK:
        raise SystemExit("[FAIL] PIL 未安装：占位图绘制模式需要 Pillow（--normals 模式不需要）")
    if "--icons" in sys.argv:
        made = make_icons()
        print(f"已生成 {len(made)} 张图标占位图 → {ICON_DIR}")
        return
    if "--anim" in sys.argv:
        count = make_anim_strips()
        print(f"已生成 {count} 条伪序列帧（6 动作 × 4 方向/职业）→ {CHAR_DIR}/<class_id>/")
        return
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
    icons = make_icons()
    print(f"已生成 {count} 张单位占位图 → {CHAR_DIR}")
    print(f"已生成 3 张地形占位图 → {TILE_DIR}")
    print(f"已生成 {len(variants)} 张高度变体图（3 地貌 x h2~h4）→ {TILE_DIR}")
    print(f"已生成 {len(icons)} 张图标占位图（技能/buff/属性）→ {ICON_DIR}")


if __name__ == "__main__":
    main()

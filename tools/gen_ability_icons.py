#!/usr/bin/env python3
"""gen_ability_icons.py — 为 ability-db 缺图能力生成 32×32 像素风正式图标。
风格对齐 assets/icons 现有正式图：纯色类目底色 + 深色剪影/描边 + 单一主体居中。
用法：python3 tools/gen_ability_icons.py
"""
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIZE = 32


def canvas(bg, border):
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, SIZE - 1, SIZE - 1], fill=bg)
    d.rectangle([0, 0, SIZE - 1, 0], fill=border)
    d.rectangle([0, SIZE - 1, SIZE - 1, SIZE - 1], fill=border)
    d.rectangle([0, 0, 0, SIZE - 1], fill=border)
    d.rectangle([SIZE - 1, 0, SIZE - 1, SIZE - 1], fill=border)
    return img, d


def save(img, category, iid):
    path = os.path.join(ROOT, "assets", "icons", category, iid + ".png")
    img.save(path)
    print("written:", os.path.relpath(path, ROOT))


def sharp_blade():
    """天赋·利刃：斜向长剑剪影（钢铁色），深红底。"""
    img, d = canvas("#7d1f1f", "#521212")
    blade = [(24, 4), (27, 7), (12, 22), (9, 25), (8, 24), (7, 23), (10, 20)]
    d.polygon(blade, fill="#d6d6e2")
    d.line([(24, 4), (10, 20)], fill="#f2f2f8", width=1)      # 刃口高光
    d.line([(10, 20), (7, 23)], fill="#8f8fa0", width=1)       # 剑尖暗部
    d.polygon([(8, 22), (11, 25), (8, 28), (5, 25)], fill="#3a2a1a")  # 护手
    d.polygon([(6, 27), (9, 30), (7, 31), (4, 28)], fill="#5a4028")   # 握柄
    return img


def iron_body():
    """天赋·铁壁：盾牌剪影，石板蓝底。"""
    img, d = canvas("#2e3a52", "#1c2438")
    shield = [(16, 5), (26, 10), (26, 18), (16, 28), (6, 18), (6, 10)]
    d.polygon(shield, fill="#8a9ab8")
    d.line([(16, 5), (26, 10), (26, 18), (16, 28), (6, 18), (6, 10), (16, 5)],
           fill="#4a5878", width=2)
    d.line([(16, 7), (16, 26)], fill="#b8c4da", width=1)   # 中脊高光
    return img


def shadow_step():
    """技能·影袭：横刺匕首 + 速度线，暗影紫底。"""
    img, d = canvas("#3d2a56", "#271a3a")
    for y in (12, 17, 22):                                   # 速度线
        d.line([(3, y), (10, y)], fill="#6b4d99", width=2)
    d.polygon([(10, 13), (24, 9), (29, 14), (24, 19), (10, 22)],
              fill="#1c1030")                                # 刀身剪影
    d.line([(12, 15), (26, 13)], fill="#8f6fd0", width=1)    # 刃光
    d.rectangle([6, 14, 11, 21], fill="#54406e")             # 握柄
    d.rectangle([4, 13, 7, 22], fill="#3a2a52")              # 刀镡
    return img


def holy_light():
    """技能·圣光术：金色光辉十字，暖白底。"""
    img, d = canvas("#f2e6c8", "#c9b184")
    d.ellipse([8, 8, 24, 24], fill="#fff4d0")                # 光晕
    for cx, cy in [(6, 6), (26, 6), (6, 26), (26, 26)]:      # 四角小光芒
        d.rectangle([cx - 1, cy - 1, cx + 1, cy + 1], fill="#e8c860")
    gold, edge = "#d9a521", "#8a6512"
    d.rectangle([14, 8, 18, 24], fill=gold)                  # 十字竖
    d.rectangle([8, 13, 24, 17], fill=gold)                  # 十字横
    d.rectangle([14, 8, 18, 24], outline=edge)
    d.rectangle([8, 13, 24, 17], outline=edge)
    return img


def atk_up():
    """buff·攻击强化：上扬箭头 + 两侧冲刺刻线，草绿底（对齐 rage）。"""
    img, d = canvas("#3f8f3f", "#266126")
    dark = "#14260f"
    d.line([(6, 10), (10, 6)], fill=dark, width=2)           # 左上冲刺刻线
    d.line([(22, 6), (26, 10)], fill=dark, width=2)          # 右上冲刺刻线
    d.polygon([(16, 4), (25, 14), (7, 14)], fill=dark)       # 箭头头部
    d.rectangle([14, 14, 18, 27], fill=dark)                 # 箭杆
    return img


def poison():
    """buff·中毒：骷髅剪影，病绿底。"""
    img, d = canvas("#5c7a2a", "#3d521c")
    bone, dark = "#e8e4d0", "#24300f"
    d.ellipse([10, 7, 22, 19], fill=bone)                      # 头骨
    d.rectangle([13, 17, 19, 23], fill=bone)                 # 下颚
    d.rectangle([12, 11, 15, 15], fill=dark)                 # 左眼
    d.rectangle([17, 11, 20, 15], fill=dark)                 # 右眼
    d.rectangle([15, 15, 17, 17], fill=dark)                 # 鼻
    for x in (13, 16):
        d.line([(x, 19), (x, 23)], fill=dark, width=1)       # 齿缝
    return img


def knockback():
    """技能·击退：冲撞箭头 + 右缘撞击波，钢青底。"""
    img, d = canvas("#31435f", "#1e2c42")
    steel, hi = "#c8d2e4", "#eef2fa"
    d.rectangle([4, 14, 17, 18], fill=steel)                 # 箭杆
    d.polygon([(17, 8), (26, 16), (17, 24)], fill=steel)     # 箭头
    d.line([(5, 15), (16, 15)], fill=hi, width=1)            # 杆部高光
    dark = "#5a6c8c"
    for y in (9, 16, 23):                                    # 右缘撞击波（三点迸裂）
        d.line([(28, y), (30, y)], fill=dark, width=2)
    d.point([(26, 12), (26, 20)], fill=dark)                 # 撞击碎屑
    return img


def guard():
    """技能·承伤：双盾叠护（前盾完整 + 后盾右上探出），暗岩青底。"""
    img, d = canvas("#2e4a44", "#1c322d")
    back, back_edge = "#5f7a72", "#3d524c"
    front, front_edge = "#9ab4ac", "#647f77"
    d.polygon([(17, 4), (27, 9), (27, 17), (17, 27), (7, 17), (7, 9)],
              fill=back)                                     # 后盾
    d.line([(17, 4), (27, 9), (27, 17), (17, 27), (7, 17), (7, 9), (17, 4)],
           fill=back_edge, width=1)
    shield = [(13, 8), (23, 13), (23, 20), (13, 29), (3, 20), (3, 13)]
    d.polygon(shield, fill=front)                            # 前盾（左下探出）
    d.line([(13, 8), (23, 13), (23, 20), (13, 29), (3, 20), (3, 13), (13, 8)],
           fill=front_edge, width=1)
    d.line([(13, 10), (13, 27)], fill="#c8dcd4", width=1)    # 前盾中脊高光
    return img


ICONS = [
    ("talents", "sharp-blade", sharp_blade),
    ("talents", "iron-body", iron_body),
    ("skills", "shadow-step", shadow_step),
    ("skills", "holy-light", holy_light),
    ("skills", "knockback", knockback),
    ("skills", "guard", guard),
    ("buffs", "atk-up", atk_up),
    ("buffs", "poison", poison),
]


def main():
    for category, iid, draw in ICONS:
        save(draw(), category, iid)


if __name__ == "__main__":
    main()

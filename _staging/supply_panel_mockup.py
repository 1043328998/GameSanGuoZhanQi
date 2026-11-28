# -*- coding: utf-8 -*-
"""辎重面板三竖条改版简易示意图（supply_panel_mockup.png）"""
from PIL import Image, ImageDraw, ImageFont
import os

W, H = 1280, 800
img = Image.new("RGB", (W, H), (24, 28, 26))
d = ImageDraw.Draw(img)

FONT = "C:/Windows/Fonts/msyh.ttc"
def f(sz, bold=False):
    fp = "C:/Windows/Fonts/msyhbd.ttc" if bold and os.path.exists("C:/Windows/Fonts/msyhbd.ttc") else FONT
    return ImageFont.truetype(fp, sz)

C_TEXT = (235, 240, 235)
C_DIM = (158, 166, 158)
C_LINE = (90, 98, 90)
C_CARD = (44, 50, 46)
C_ACCENT = (214, 178, 94)
C_BADGE = (168, 60, 54)

# ---- 背景示意：棋盘格战场（表达「面板无背景、直接浮在战场上」） ----
for y in range(0, H - 400, 40):
    for x in range(0, W, 40):
        if (x // 40 + y // 40) % 2 == 0:
            d.rectangle([x, y, x + 39, y + 39], fill=(30, 36, 33))

# ---- 面板区（无背景，只有内容 + 分隔线） ----
PX0, PY0, PX1, PY1 = 40, H - 380, W - 40, H - 36

# 标题行
d.text((PX0, PY0 + 6), "辎重 120 / 上限 300　　本回合：增援 2 · 技能 1", font=f(20, True), fill=C_TEXT)
tw = d.textlength("辎重 120 / 上限 300　　本回合：增援 2 · 技能 1", font=f(20, True))
d.text((PX0 + tw + 24, PY0 + 10), "（面板无背景，浮于战场之上）", font=f(15), fill=C_DIM)
d.text((PX1 - 60, PY0 + 6), "✕ 关闭", font=f(17), fill=C_DIM)
d.line([PX0, PY0 + 42, PX1, PY0 + 42], fill=C_LINE, width=2)

COL_Y0 = PY0 + 56
COL_H = PY1 - COL_Y0 - 6

# 三竖条：预备池 3/5 | 复阵 1/5 | 全局技能 1/5
total_w = PX1 - PX0
w_res = int(total_w * 3 / 5)
w_col = int((total_w - w_res) / 2)
x_res, x_resp = PX0, PX0 + w_res + 8
x_skill = x_resp + w_col + 8

def column_title(x, title, note):
    d.text((x, COL_Y0), title, font=f(17, True), fill=C_ACCENT)
    d.text((x, COL_Y0 + 24), note, font=f(12), fill=C_DIM)

def card(x, y, s, name, sub, grey=False, badge=None, badge_col=C_BADGE):
    bg = (58, 60, 58) if grey else C_CARD
    d.rounded_rectangle([x, y, x + s, y + s], 8, fill=bg, outline=C_LINE, width=2)
    # 头像占位（圆 + 字）
    cx, cy = x + s // 2, y + s // 2 - 6
    r = s // 3
    d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=C_DIM if grey else C_ACCENT, width=2)
    nf = f(15)
    nw = d.textlength(name, font=nf)
    d.text((cx - nw / 2, cy - 9), name, font=nf, fill=C_DIM if grey else C_TEXT)
    # 正下方：辎重消耗
    sf = f(13)
    sw = d.textlength(sub, font=sf)
    d.text((cx - sw / 2, y + s - 18), sub, font=sf, fill=C_DIM if grey else C_ACCENT)
    if badge is not None:
        bx, by, bs = x + s - 22, y - 6, 26
        d.ellipse([bx, by, bx + bs, by + bs], fill=badge_col, outline=(255, 255, 255), width=1)
        bf = f(14, True)
        bw = d.textlength(str(badge), font=bf)
        d.text((bx + bs / 2 - bw / 2, by + 4), str(badge), font=bf, fill=(255, 255, 255))
    if grey:
        ov = Image.new("RGBA", (s + 1, 20), (20, 20, 20, 200))
        img.paste(ov, (x, y + s // 2 - 10), ov)
        gf = f(14, True)
        gw = d.textlength("已上阵", font=gf)
        d.text((x + s / 2 - gw / 2, y + s // 2 - 10), "已上阵", font=gf, fill=(255, 255, 255))

S = 60
GAP = 10
MINI_GAP = 12

# ---- 预备池（3/5，两排头像） ----
column_title(x_res, "预备池", "点选后点棋盘辎重点上阵")
names = ["重盾", "剑卫", "枪卫", "弓手", "策士", "医师", "斥候", "法师"]
costs = ["辎重 25", "辎重 20", "辎重 20", "辎重 18", "辎重 22", "辎重 18", "辎重 15", "辎重 26"]
per_row = max(1, (w_res - 16) // (S + GAP))
for i, nm in enumerate(names):
    row, coln = divmod(i, per_row)
    x = x_res + coln * (S + GAP)
    y = COL_Y0 + 48 + row * (S + 34)
    grey = (nm == "弓手")
    sub = "已上阵" if grey else costs[i]
    card(x, y, S, nm, sub, grey=grey)

# ---- 复阵（1/5，两列小网格；头像 + 冷却角标） ----
column_title(x_resp, "复阵", "阵亡冷却后重上阵")
resp = [("剑卫", "辎重 15", None, False), ("医师", "辎重 12", "2", False),
	("法师", "辎重 20", "1", False), ("斥候", "不可复阵", None, True)]
for i, (nm, sub, badge, grey) in enumerate(resp):
    row, coln = divmod(i, 2)
    x = x_resp + coln * (S + MINI_GAP)
    y = COL_Y0 + 48 + row * (S + 28)
    card(x, y, S, nm, sub, grey=grey, badge=badge)

# ---- 全局技能（1/5，图标 + 消耗，右侧技能名） ----
column_title(x_skill, "全局技能", "点选后选择目标")
sk = [("击", "全军突击", "辎重 30"), ("冰", "寒冰领域", "辎重 24"), ("补", "紧急补给", "辎重 16")]
for i, (ic, nm, sub) in enumerate(sk):
    y = COL_Y0 + 48 + i * (S + 28)
    card(x_skill, y, S, ic, sub)
    d.text((x_skill + S + 12, y + 22), nm, font=f(15), fill=C_TEXT)

# 列分隔线
for x in (x_resp - 5, x_skill - 5):
    d.line([x, COL_Y0, x, PY1 - 8], fill=C_LINE, width=1)

# 图例
ly = PY1 + 2
d.text((PX0, ly - 2), "角标数字 = 剩余冷却回合；置灰 = 不可操作；头像正下方数字 = 辎重消耗", font=f(13), fill=C_DIM)

out = r"D:\game-01\_staging\supply_panel_mockup.png"
img.save(out)
print(out)

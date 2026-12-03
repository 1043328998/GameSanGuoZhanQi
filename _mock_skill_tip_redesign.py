# -*- coding: utf-8 -*-
"""技能信息卡 改前/改后 对比效果图（TitledTip 版式模拟）"""
from PIL import Image, ImageDraw, ImageFont

F = r"C:\Windows\Fonts\msyh.ttc"
FB = r"C:\Windows\Fonts\msyhbd.ttc"

def font(size, bold=False):
    return ImageFont.truetype(FB if bold else F, size)

W, H = 1500, 760
img = Image.new("RGB", (W, H), (34, 30, 26))
d = ImageDraw.Draw(img)

TITLE = font(30, True)
SEC = font(22, True)
BODY = font(20)
SMALL = font(18)
NUM = font(20, True)

GOLD = (242, 231, 199)
DIM = (176, 168, 152)
MPBLUE = (140, 184, 255)
RED = (235, 120, 110)
GREEN = (150, 214, 150)
LINE = (94, 84, 68)
PANEL = (46, 41, 35)
BAND = (58, 50, 40)
BUFF_BG = (38, 48, 66)

def panel(x, y, w, h):
    d.rounded_rectangle([x, y, x + w, y + h], radius=10, fill=PANEL, outline=LINE, width=2)

def band(x, y, w, text, color=GOLD, size=26):
    d.rounded_rectangle([x, y, x + w, y + 54], radius=10, fill=BAND)
    d.rectangle([x, y + 30, x + w, y + 54], fill=BAND)
    f = font(size, True)
    tw = d.textlength(text, font=f)
    d.text((x + (w - tw) / 2, y + 12), text, font=f, fill=color)

def row(x, y, label, value, vcolor=GOLD, lab_w=64):
    d.text((x, y), label, font=BODY, fill=DIM)
    d.text((x + lab_w, y), value, font=BODY, fill=vcolor)
    return y + 30

def divider(x, y, w):
    d.line([x, y, x + w, y], fill=LINE, width=2)
    return y + 14

def section_head(x, y, text, color=GOLD):
    d.text((x, y), text, font=SEC, fill=color)
    return y + 32

# ============ 标题 ============
d.text((60, 30), "技能信息卡 · 改前 / 改后 对比（以「箭雨」为例）", font=TITLE, fill=GOLD)

# ============ 左：改前 ============
panel(60, 100, 560, 480)
band(60, 100, 560, "箭雨")
y = 176
d.text((84, y), "MP 消耗：4　　冷却：2", font=BODY, fill=DIM); y += 32
d.text((84, y), "物理伤害 · 结算防御", font=BODY, fill=DIM); y += 36
desc = "选择射程内格子（含敌方所在格），对菱形1格内所" \
       "有单位造成 18 点伤害并施加【碎甲】1回合（不分敌我）"
# 模拟自动换行
line1 = desc[:26]
line2 = desc[26:]
d.text((84, y), line1, font=BODY, fill=(210, 204, 190)); y += 30
d.text((84, y), line2, font=BODY, fill=(210, 204, 190)); y += 40
d.text((84, y), "问题：", font=SMALL, fill=RED); y += 28
for t in ["· MP/冷却挤一行，距离、范围没有独立字段",
          "· 射程、范围、伤害、buff 全混在一句话里",
          "· 玩家要从长文本中自己拆解关键数值",
          "· buff 只有名字，看不出具体效果和时长"]:
    d.text((84, y), t, font=SMALL, fill=DIM); y += 27

# ============ 右：改后 ============
panel(700, 100, 560, 560)
band(700, 100, 560, "箭雨")
y = 176
# ① 消耗区（字段表）
y = row(724, y, "消耗", "MP ", MPBLUE)  # label row
d.text((724, y - 30), "消耗", font=BODY, fill=DIM)
d.text((724 + 64, y - 30), "MP ", font=BODY, fill=DIM)
d.text((724 + 64 + d.textlength("MP ", font=BODY), y - 30), "4", font=NUM, fill=MPBLUE)
y = y  # continue
d.text((724 + 200, y - 30), "冷却 ", font=BODY, fill=DIM)
d.text((724 + 200 + d.textlength("冷却 ", font=BODY), y - 30), "2 回合", font=NUM, fill=(230, 200, 160))
y += 8
y = divider(724, y, 512)
# ② 属性区
d.text((724, y), "施法距离", font=BODY, fill=DIM)
d.text((724 + 100, y), "2 格", font=NUM, fill=GOLD)
d.text((724 + 200, y), "效果范围", font=BODY, fill=DIM)
d.text((724 + 300, y), "菱形 1 格", font=NUM, fill=GOLD)
d.text((724 + 420, y), "不分敌我", font=SMALL, fill=RED)
y += 32
d.text((724, y), "伤害类型", font=BODY, fill=DIM)
d.text((724 + 100, y), "物理 · 结算防御", font=BODY, fill=GOLD)
y += 38
y = divider(724, y, 512)
# ③ 效果区
y = section_head(724, y, "技能效果")
d.text((724, y), "对范围内所有单位造成 ", font=BODY, fill=(210, 204, 190))
w1 = d.textlength("对范围内所有单位造成 ", font=BODY)
d.text((724 + w1, y), "18", font=NUM, fill=RED)
w2 = w1 + d.textlength("18", font=NUM)
d.text((724 + w2, y), " 点伤害", font=BODY, fill=(210, 204, 190))
y += 34
# ④ Buff 区
y = section_head(724, y, "施加 Buff", color=(160, 200, 255))
bx, by, bw, bh = 724, y, 512, 96
d.rounded_rectangle([bx, by, bx + bw, by + bh], radius=8, fill=BUFF_BG, outline=(90, 120, 170), width=1)
d.text((bx + 16, by + 12), "碎甲", font=font(22, True), fill=(160, 200, 255))
d.text((bx + 90, by + 14), "防御 -2 · 持续 1 回合", font=BODY, fill=(210, 204, 190))
d.text((bx + 16, by + 52), "重复施加刷新持续时间（仅覆盖本次交战）", font=SMALL, fill=DIM)
y += bh + 20
y = divider(724, y, 512)
d.text((724, y), "备注：选择射程内格子（含敌方所在格）", font=SMALL, fill=DIM)

# 底部说明
notes = [
    ("改后版式：", True), ("· 六个信息维度各自独立成行/成区，一眼可扫", False),
    ("· 标签灰、数值亮蓝/金，关键数字标红", False),
    ("· Buff 独立成块：名称 + 效果 + 时长，不再埋在句子里", False),
    ("· 数据全部来自 skills.json 结构化字段，不依赖描述长句", False)]
y = 690
x = 60
for t, b in notes:
    f = font(19, b)
    c = GOLD if b else DIM
    if x + d.textlength(t, font=f) > W - 40:
        x = 60
        y += 30
    d.text((x, y), t, font=f, fill=c)
    x += d.textlength(t, font=f) + 28

out = r"D:\game-01\_mock_skill_tip_redesign.png"
img.save(out)
print(out)

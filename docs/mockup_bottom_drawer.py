# -*- coding: utf-8 -*-
"""底部抽屉（天地劫式）界面样式图：1152x648 真实窗口比例，PIL 绘制，仅用于方案评审"""
from PIL import Image, ImageDraw, ImageFont

W, H = 1152, 648
F = r"C:\Users\10433\AppData\Roaming\kimi-desktop\daimon-share\daimon\runtime\python\fonts"
def font(sz, bold=False):
    return ImageFont.truetype(f + ("/NotoSansSC-Bold.ttf" if bold else "/NotoSansSC-Regular.ttf"), sz)

img = Image.new("RGB", (W, H), (24, 30, 24))
d = ImageDraw.Draw(img)

# ---------- 棋盘（12x10，格 56px，起点 250,40） ----------
GX, GY, CS = 250, 40, 56
PLAIN, FOREST, OBST = (58, 76, 58), (42, 68, 44), (78, 78, 84)
terr = {}
for x in range(2, 5):
    for y in range(1, 4):
        terr[(x, y)] = FOREST
terr[(3, 3)] = OBST; terr[(4, 3)] = OBST; terr[(3, 4)] = OBST
for x in range(8, 11):
    terr[(x, 6)] = FOREST
terr[(9, 2)] = OBST
for cx in range(12):
    for cy in range(10):
        x0, y0 = GX + cx * CS, GY + cy * CS
        d.rectangle([x0, y0, x0 + CS - 1, y0 + CS - 1], fill=terr.get((cx, cy), PLAIN))
        d.rectangle([x0, y0, x0 + CS - 1, y0 + CS - 1], outline=(48, 62, 48))
# 选中单位 铁卫 2x2 @(4,5)，黄框
d.rectangle([GX+4*CS+2, GY+5*CS+2, GX+6*CS-3, GY+7*CS-3], fill=(70, 118, 200), outline=(240, 200, 60), width=3)
# 法师 1x1 @(6,6) 蓝
d.rectangle([GX+6*CS+6, GY+6*CS+6, GX+7*CS-7, GY+7*CS-7], fill=(88, 138, 220), outline=(40, 60, 110))
# 敌人 1x1 @(8,3) 与 @(9,7) 红
for ex, ey in [(8, 3), (9, 7)]:
    d.rectangle([GX+ex*CS+6, GY+ey*CS+6, GX+(ex+1)*CS-7, GY+(ey+1)*CS-7], fill=(200, 82, 70), outline=(120, 40, 34))
# 单位血条
def unit_bar(x, y, w, ratio):
    d.rectangle([x, y, x + w, y + 4], fill=(12, 14, 12))
    d.rectangle([x + 1, y + 1, x + 1 + int((w - 2) * ratio), y + 3], fill=(92, 200, 92))
unit_bar(GX+4*CS+6, GY+7*CS+2, 100, 1.0)
unit_bar(GX+6*CS+8,  GY+7*CS-4, 40, 0.8)
unit_bar(GX+8*CS+8,  GY+4*CS-4, 40, 0.55)
unit_bar(GX+9*CS+8,  GY+8*CS-4, 40, 0.55)

# ---------- 顶栏 ----------
d.text((12, 36), "当前回合：玩家 · 第3回合", font=font(16), fill=(228, 232, 226))
for i, t in enumerate(["结束回合", "保存", "读取"]):
    y = 64 + i * 30
    d.rectangle([12, y, 92, y + 24], fill=(30, 38, 30), outline=(110, 130, 110))
    tw = d.textlength(t, font=font(13))
    d.text((12 + (80 - tw) / 2, y + 4), t, font=font(13), fill=(220, 226, 220))
hint = "左键：选择/移动/攻击 · 右键：取消 · 中键或空格+左键拖拽：平移 · 滚轮：缩放 · F9：GM面板"
d.text(((W - d.textlength(hint, font=font(13))) / 2, 10), hint, font=font(13), fill=(190, 198, 190))

# ---------- 预估面板（顶部居中，天地劫三栏） ----------
fx, fy, fw, fh = 316, 40, 520, 92
d.rectangle([fx, fy, fx + fw, fy + fh], fill=(16, 20, 16), outline=(96, 116, 96))
def fc_card(x, name, hp, mhp, after, color):
    d.rectangle([x, fy + 8, x + 150, fy + fh - 8], fill=(28, 34, 28), outline=(70, 84, 70))
    d.text((x + 10, fy + 14), name, font=font(14, True), fill=color)
    d.rectangle([x + 10, fy + 40, x + 140, fy + 48], fill=(12, 14, 12))
    d.rectangle([x + 11, fy + 41, x + 11 + int(127 * hp / mhp), fy + 47], fill=(92, 200, 92))
    d.rectangle([x + 11 + int(127 * after / mhp), fy + 41, x + 138, fy + 47], fill=(190, 60, 50))
    d.text((x + 10, fy + 54), "%d → %d" % (hp, after), font=font(12), fill=(200, 206, 200))
fc_card(fx + 10, "铁卫", 34, 34, 22, (120, 170, 240))
d.text((fx + 178, fy + 34), "VS", font=font(18, True), fill=(220, 190, 90))
fc_card(fx + 190 + 130, "咒术师", 18, 18, 6, (240, 130, 120))
d.text((fx + 165, fy + 66), "伤害 12 · 暴击 15%", font=font(11), fill=(180, 188, 180))

# ---------- 指令菜单（铁卫右侧） ----------
mx, my = 604, 306
for i, t in enumerate(["攻击", "技能", "待机"]):
    y = my + i * 28
    d.rectangle([mx, y, mx + 88, y + 25], fill=(30, 38, 30), outline=(110, 130, 110))
    tw = d.textlength(t, font=font(14))
    d.text((mx + (88 - tw) / 2, y + 3), t, font=font(14), fill=(220, 226, 220))

# ---------- 底部抽屉（140px，半透明覆盖棋盘下缘） ----------
DW = Image.new("RGBA", (W, 140), (14, 18, 14, 235))
img.paste(DW, (0, H - 140), DW)
d = ImageDraw.Draw(img)
DY = H - 140
d.line([(0, DY), (W, DY)], fill=(96, 116, 96), width=2)

def vline(x):
    d.line([(x, DY + 14), (x, H - 14)], fill=(60, 72, 60))

Z1X, Z2X, Z3X = 20, 320, 672
vline(Z2X - 14); vline(Z3X - 14)

# 左段：身份 + 血蓝条
d.text((Z1X, DY + 16), "铁卫", font=font(21, True), fill=(120, 170, 240))
d.text((Z1X + 60, DY + 22), "Lv.5", font=font(13), fill=(158, 166, 158))
d.text((Z1X, DY + 48), "护卫 · 玩家", font=font(13), fill=(158, 166, 158))
d.rectangle([Z1X, DY + 74, Z1X + 170, DY + 84], fill=(12, 14, 12))
d.rectangle([Z1X + 1, DY + 75, Z1X + 169, DY + 83], fill=(92, 200, 92))
d.text((Z1X + 178, DY + 72), "34/34", font=font(12), fill=(210, 216, 210))
d.rectangle([Z1X, DY + 96, Z1X + 170, DY + 106], fill=(12, 14, 12))
d.rectangle([Z1X + 1, DY + 97, Z1X + 1 + int(168 * 0.6), DY + 105], fill=(76, 140, 255))
d.text((Z1X + 178, DY + 94), "6/10 · 回合+1", font=font(12), fill=(158, 166, 158))

# 中段：属性 2列x3行，图标 + 修正变色
STATS = [("攻", "8 ▲", (120, 220, 130), "+3"), ("防", "2 ▼", (240, 110, 100), "-2"),
         ("技巧", "11", (228, 232, 226), ""), ("移动", "4", (228, 232, 226), ""),
         ("射程", "1", (228, 232, 226), "")]
STAT_HUE = {"攻": (120, 60, 56), "防": (56, 76, 120), "技巧": (128, 108, 48), "移动": (52, 96, 60), "射程": (92, 64, 110)}
for i, (nm, val, vc, delta) in enumerate(STATS):
    cx = Z2X + (i % 2) * 160
    cy = DY + 18 + (i // 2) * 38
    hue = STAT_HUE[nm]
    d.rectangle([cx, cy, cx + 24, cy + 24], fill=hue, outline=(140, 150, 140))
    tw = d.textlength(nm[0], font=font(13, True))
    d.text((cx + (24 - tw) / 2, cy + 4), nm[0], font=font(13, True), fill=(240, 242, 238))
    d.text((cx + 32, cy + 3), "%s  " % nm, font=font(14), fill=(190, 198, 190))
    vx = cx + 32 + d.textlength("%s  " % nm, font=font(14))
    d.text((vx, cy + 1), val, font=font(16, True), fill=vc)
    if delta:
        dx2 = vx + d.textlength(val + " ", font=font(16, True))
        d.text((dx2, cy + 5), "(%s)" % delta, font=font(11), fill=vc)

# 右段：主动 / 被动 / 状态
def icon_sq(x, y, s, ch, bg, fg=(240, 242, 238), border=None):
    d.rectangle([x, y, x + s, y + s], fill=bg, outline=border or (140, 150, 140))
    tw = d.textlength(ch, font=font(12, True))
    d.text((x + (s - tw) / 2, y + s / 2 - 8), ch, font=font(12, True), fill=fg)

# 主动行：技能图标 + 文本
d.text((Z3X, DY + 16), "主动", font=font(12), fill=(158, 166, 158))
for i, (sk, mp, st) in enumerate([("火球术", "MP3", "可使用"), ("重击", "MP1", "可使用")]):
    x = Z3X + 44 + i * 200
    icon_sq(x, DY + 12, 22, sk[0], (150, 84, 44))
    d.text((x + 30, DY + 15), "%s  %s · %s" % (sk, mp, st), font=font(13), fill=(228, 232, 226))
# 被动行
d.text((Z3X, DY + 56), "被动", font=font(12), fill=(158, 166, 158))
icon_sq(Z3X + 44, DY + 50, 22, "冥", (216, 158, 52), fg=(30, 22, 8))
d.text((Z3X + 74, DY + 53), "冥想", font=font(13), fill=(228, 232, 226))
# 状态行：buff 芯片（角标 + 绿/红框）
d.text((Z3X, DY + 96), "状态", font=font(12), fill=(158, 166, 158))
BUFFS = [("狂", (110, 210, 120), "3"), ("专", (110, 210, 120), "2"), ("弱", (230, 90, 80), "2")]
bx = Z3X + 44
for ch, bd, badge in BUFFS:
    d.rectangle([bx, DY + 90, bx + 26, DY + 116], fill=(36, 44, 36), outline=bd, width=2)
    tw = d.textlength(ch, font=font(14, True))
    d.text((bx + (26 - tw) / 2, DY + 94), ch, font=font(14, True), fill=(228, 232, 226))
    d.rectangle([bx + 18, DY + 90, bx + 26, DY + 98], fill=(20, 24, 20))
    tw = d.textlength(badge, font=font(9, True))
    d.text((bx + 22 - tw / 2, DY + 90), badge, font=font(9, True), fill=(240, 220, 120))
    bx += 36
d.text((bx + 6, DY + 96), "悬停查看详情", font=font(11), fill=(130, 140, 130))

# tooltip 示例（狂暴）
tx, ty = 880, DY - 86
d.rectangle([tx, ty, tx + 250, ty + 72], fill=(18, 22, 18), outline=(140, 160, 140))
d.text((tx + 10, ty + 6), "狂暴", font=font(13, True), fill=(228, 232, 226))
d.text((tx + 10, ty + 26), "攻击 +3（剩余 3 回合）", font=font(12), fill=(120, 220, 130))
d.text((tx + 10, ty + 46), "来源：咒术师 · 3回合内攻击 +3", font=font(11), fill=(158, 166, 158))
d.line([(tx + 30, ty + 72), (Z3X + 57, DY + 90)], fill=(140, 160, 140), width=1)

# ---------- 标注图例 ----------
lx, ly = 946, 170
d.rectangle([lx, ly, lx + 196, ly + 158], fill=(16, 20, 16), outline=(200, 180, 90))
items = ["① 选中升起·点空地收起", "② 图标 icon_db 三级回退", "③ 角标 = 剩余回合", "④ 绿框增益/红框减益", "⑤ 修正值变色+悬停明细", "⑥ 技能图标入主动行"]
d.text((lx + 10, ly + 8), "标注", font=font(12, True), fill=(240, 210, 90))
for i, t in enumerate(items):
    d.text((lx + 10, ly + 30 + i * 20), t, font=font(11), fill=(220, 224, 218))
# 角标圆点
for (px, py, num) in [(Z1X - 2, DY - 16, "1")]:
    d.ellipse([px, py, px + 16, py + 16], fill=(240, 210, 90))
    tw = d.textlength(num, font=font(11, True))
    d.text((px + 8 - tw / 2, py + 2), num, font=font(11, True), fill=(20, 24, 20))
for (px, py, num) in [(Z2X + 150, DY + 10, "5"), (Z3X + 200, DY + 40, "2"), (Z3X + 260, DY + 84, "3"), (Z3X + 300, DY + 84, "4")]:
    d.ellipse([px, py, px + 16, py + 16], fill=(240, 210, 90))
    tw = d.textlength(num, font=font(11, True))
    d.text((px + 8 - tw / 2, py + 2), num, font=font(11, True), fill=(20, 24, 20))

img.save(r"D:\game-01\docs\底部抽屉样式图.png")
print("saved", img.size)

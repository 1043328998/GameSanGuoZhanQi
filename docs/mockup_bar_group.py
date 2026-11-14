# 战场单位状态条组：现状复刻 vs 调整方案 对照 mockup
# 几何严格按 scripts/unit.gd 现状代码推算（cell=64, 1x1 常规单位 / 2x2 Boss）
# 方案部分按《战场单位状态条组调整方案》P0/P1 提案绘制
from PIL import Image, ImageDraw, ImageFont

S = 3  # 放大倍数
FONT = r"C:\Users\10433\AppData\Roaming\kimi-desktop\daimon-share\daimon\runtime\python\fonts\NotoSansSC-Regular.ttf"
FONT_B = r"C:\Users\10433\AppData\Roaming\kimi-desktop\daimon-share\daimon\runtime\python\fonts\NotoSansSC-Bold.ttf"

def sc(v): return int(round(v * S))

# ---- 现状色值（unit.gd 常量原样）----
HP_FILL_P = (0.35, 0.85, 0.40)
HP_FRAME_P = (0.10, 0.20, 0.34)
MP_FILL = (0.30, 0.55, 1.00)
MP_FILL_NEW = (0.45, 0.65, 1.00)
DARK = (0.06, 0.06, 0.08)
SHIELD = (0.80, 0.84, 0.88)
GOLD = (1.0, 0.82, 0.25)
PLAYER = (0.30, 0.55, 0.85)

def C(c, a=255):
    return (int(c[0]*255), int(c[1]*255), int(c[2]*255), a)

W, H = 5*340*S//S, 400  # 逻辑尺寸，后面再放大
PANEL_W, PANEL_H = 340, 400
img = Image.new("RGB", (PANEL_W*5, PANEL_H), (24, 26, 30))
d = ImageDraw.Draw(img, "RGBA")

f_title = ImageFont.truetype(FONT_B, 16)
f_sub = ImageFont.truetype(FONT, 12)

def ground(px, py, pw, ph):
    d.rectangle([px, py, px+pw, py+ph], fill=(96, 118, 62))
    for i in range(0, pw, 14):
        for j in range(0, ph, 14):
            if (i//14 + j//14) % 3 == 0:
                d.rectangle([px+i, py+j, px+i+13, py+j+13], fill=(90, 112, 58))
    d.rectangle([px+pw-70, py+ph-46, px+pw-6, py+ph-6], fill=(178, 152, 96))  # 沙地块
    d.rectangle([px+8, py+ph-30, px+52, py+ph-8], fill=(160, 136, 86))

def body(ox, oy, s):
    d.rectangle([ox-s/2, oy-s/2, ox+s/2, oy+s/2], fill=(38, 42, 52))
    d.rectangle([ox-s/2, oy-s/2, ox+s/2, oy-s/2+3], fill=(52, 58, 72))

def chip(x, y, w, h, border=PLAYER):
    d.rectangle([x, y, x+w, y+h], fill=(26, 30, 26), outline=C(border), width=2)
    # 职业图标占位：小金盾
    cx, cy = x+w/2, y+h/2
    d.polygon([(cx, cy-6), (cx+5, cy-3), (cx+4, cy+4), (cx, cy+7), (cx-4, cy+4), (cx-5, cy-3)],
              fill=(214, 178, 92), outline=(120, 96, 40))

def bar_current(ox, oy, shield):
    """现状：1x1@64。chip 12x19 + HP 22x12 + MP 22x6，组贴色块内部顶缘。"""
    s = 64 - 12
    top = oy - s/2 + 3
    drop = 4 if shield else 0
    bar_w, hp_h, mp_h = 22, 12, 6
    bar_x = ox - 4
    chip_x = bar_x - 12 - 2
    # 芯片（高=19，护盾显示时下移）
    chip(chip_x, top + drop, 12, 19)
    # HP 条底（暗蓝）+ 填充（绿，14/30）
    d.rectangle([bar_x, top+drop, bar_x+bar_w, top+drop+hp_h], fill=C(HP_FRAME_P))
    inner = bar_w - 2
    d.rectangle([bar_x+1, top+drop+1, bar_x+1+inner*14/30, top+drop+hp_h-1], fill=C(HP_FILL_P))
    # 护盾条 22x3（血条上方，组整体下移）
    if shield:
        d.rectangle([bar_x, top, bar_x+bar_w, top+3], fill=C(DARK))
        d.rectangle([bar_x+1, top+1, bar_x+1+(bar_w-2)*10/30, top+2], fill=C(SHIELD))
    # MP 条
    my = top + drop + hp_h + 1
    d.rectangle([bar_x, my, bar_x+bar_w, my+mp_h], fill=C(DARK))
    d.rectangle([bar_x+1, my+1, bar_x+1+(bar_w-2)*8/12, my+mp_h-1], fill=C(MP_FILL))

def panel_header(i, title, sub):
    x = i * PANEL_W
    d.rectangle([x, 0, x+PANEL_W-1, PANEL_H-1], outline=(60, 64, 72), width=1)
    d.text((x+14, 12), title, font=f_title, fill=(235, 238, 242))
    d.text((x+14, 36), sub, font=f_sub, fill=(150, 156, 166))

# ============ 面板 1/2：现状复刻 ============
for idx, (title, sub, has_shield) in enumerate([
    ("现状 · 无盾", "条组 36px 宽 · 血条 22px · 无刻度无数值", False),
    ("现状 · 有盾", "护盾条仅 3px 高 · 整组下移 4px 跳动", True),
]):
    panel_header(idx, title, sub)
    ox = idx*PANEL_W + PANEL_W/2
    oy = 250
    ground(idx*PANEL_W+10, 150, PANEL_W-20, 240)
    body(ox, oy, 52)
    bar_current(ox, oy, has_shield)
    d.text((idx*PANEL_W+14, 54), "HP 14/30 · 盾 10 · 蓝 8/12 —— 战场内无数值", font=f_sub, fill=(210, 120, 110))

# ============ 面板 3：方案 · 常态 ============
panel_header(2, "方案 · 常态", "悬浮头顶 · 条组 56px · 4 段刻度 · 护盾=覆盖段")
ox = 2*PANEL_W + PANEL_W/2
oy = 250
ground(2*PANEL_W+10, 150, PANEL_W-20, 240)
body(ox, oy, 52)
# 悬浮衬底板（footprint 顶缘上方 2px，圆角深底）
bar_w, hp_h, mp_h, gap = 44, 12, 6, 1
chip_w, hgap = 10, 2
total = chip_w + hgap + bar_w
px0, py0 = ox - total/2, oy - 26 - 2 - (hp_h+gap+mp_h) - 4
d.rounded_rectangle([px0-4, py0-3, px0+total+4, py0+hp_h+gap+mp_h+3], 5, fill=(10, 12, 16, 200))
chip(px0, py0, chip_w, hp_h+gap+mp_h)
bx = px0 + chip_w + hgap
inner = bar_w - 2
# HP 条 + 刻度 + 护盾覆盖段
d.rectangle([bx, py0, bx+bar_w, py0+hp_h], fill=C(HP_FRAME_P))
d.rectangle([bx+1, py0+1, bx+1+inner*14/30, py0+hp_h-1], fill=C(HP_FILL_P))
sh_w = inner*10/30
sx = bx+1+inner*14/30
d.rectangle([sx, py0+1, sx+sh_w, py0+hp_h-1], fill=(204, 214, 224, 216))
d.line([sx+sh_w-1, py0+1, sx+sh_w-1, py0+hp_h-1], fill=(120, 130, 142), width=1)
for t in (0.25, 0.5, 0.75):  # 分段刻度（压整条）
    tx = bx+1+inner*t
    d.line([tx, py0+1, tx, py0+hp_h-1], fill=(16, 30, 22), width=1)
# MP 条（提亮一档）
my = py0 + hp_h + gap
d.rectangle([bx, my, bx+bar_w, my+mp_h], fill=C(DARK))
d.rectangle([bx+1, my+1, bx+1+inner*8/12, my+mp_h-1], fill=C(MP_FILL_NEW))
d.text((2*PANEL_W+14, 54), "白段 = 护盾 10：贴血条空血段，无盾零噪音、不再跳动", font=f_sub, fill=(130, 200, 150))

# ============ 面板 4：方案 · 选中态 ============
panel_header(3, "方案 · 选中/查看态", "数值浮签（火焰纹章式详情）")
ox = 3*PANEL_W + PANEL_W/2
oy = 250
ground(3*PANEL_W+10, 150, PANEL_W-20, 240)
body(ox, oy, 52)
# 与面板3相同的悬浮条组
total = chip_w + hgap + bar_w
px0, py0 = ox - total/2, oy - 26 - 2 - (hp_h+gap+mp_h) - 4
d.rounded_rectangle([px0-4, py0-3, px0+total+4, py0+hp_h+gap+mp_h+3], 5, fill=(10, 12, 16, 200))
chip(px0, py0, chip_w, hp_h+gap+mp_h)
bx = px0 + chip_w + hgap
d.rectangle([bx, py0, bx+bar_w, py0+hp_h], fill=C(HP_FRAME_P))
d.rectangle([bx+1, py0+1, bx+1+inner*14/30, py0+hp_h-1], fill=C(HP_FILL_P))
sx = bx+1+inner*14/30
d.rectangle([sx, py0+1, sx+sh_w, py0+hp_h-1], fill=(204, 214, 224, 216))
d.line([sx+sh_w-1, py0+1, sx+sh_w-1, py0+hp_h-1], fill=(120, 130, 142), width=1)
for t in (0.25, 0.5, 0.75):
    tx = bx+1+inner*t
    d.line([tx, py0+1, tx, py0+hp_h-1], fill=(16, 30, 22), width=1)
my = py0 + hp_h + gap
d.rectangle([bx, my, bx+bar_w, my+mp_h], fill=C(DARK))
d.rectangle([bx+1, my+1, bx+1+inner*8/12, my+mp_h-1], fill=C(MP_FILL_NEW))
# 数值浮签
txt = "HP 14/30 · 盾 10 · 蓝 8/12"
f_num = ImageFont.truetype(FONT, 11)
tw = d.textlength(txt, font=f_num)
lx0 = ox - tw/2 - 7
ly0 = py0 + hp_h + gap + mp_h + 6
d.rounded_rectangle([lx0, ly0, lx0+tw+14, ly0+20], 4, fill=(10, 12, 16, 220), outline=(70, 76, 86), width=1)
d.text((lx0+7, ly0+3), txt, font=f_num, fill=(235, 238, 242))
d.text((3*PANEL_W+14, 54), "常态零噪音；选中/查看才出数字，尊重 11-08 去数字决策", font=f_sub, fill=(130, 200, 150))

# ============ 面板 5：方案 · Boss 2x2 ============
panel_header(4, "方案 · Boss 2×2", "金框保留 · 条宽随体型 108px · 数值常驻")
ox = 4*PANEL_W + PANEL_W/2
oy = 258
ground(4*PANEL_W+10, 130, PANEL_W-20, 260)
cs = 128
d.rectangle([ox-cs, oy-cs/2, ox+cs, oy+cs/2], fill=(38, 42, 52))
d.rectangle([ox-cs, oy-cs/2, ox+cs, oy-cs/2+4], fill=(52, 58, 72))
bw, hh = 108, 16
cw = 12
total = cw + 2 + bw
px0 = ox - total/2
py0 = oy - cs/2 - 2 - (hh+1+mp_h) - 4
d.rounded_rectangle([px0-5, py0-4, px0+total+5, py0+hh+1+mp_h+4], 5, fill=(10, 12, 16, 200))
chip(px0, py0, cw, hh+1+mp_h, border=(180, 60, 50))
bx = px0 + cw + 2
inn = bw - 6  # inset 3
d.rectangle([bx, py0, bx+bw, py0+hh], fill=C(GOLD))                      # 金框
d.rectangle([bx+2, py0+2, bx+bw-2, py0+hh-2], fill=C(DARK))              # 暗底
d.rectangle([bx+3, py0+3, bx+3+inn*90/150, py0+hh-3], fill=(0.92, 0.34, 0.28) and C((0.92,0.34,0.28)))
shw = inn*30/150
sx = bx+3+inn*90/150
d.rectangle([sx, py0+3, sx+shw, py0+hh-3], fill=(204, 214, 224, 216))
d.line([sx+shw-1, py0+3, sx+shw-1, py0+hh-3], fill=(120, 130, 142), width=1)
for t in (0.2, 0.4, 0.6, 0.8):
    tx = bx+3+inn*t
    d.line([tx, py0+3, tx, py0+hh-3], fill=(30, 12, 10), width=1)
my = py0 + hh + 1
d.rectangle([bx, my, bx+bw, my+mp_h], fill=C(DARK))
d.rectangle([bx+1, my+1, bx+1+(bw-2)*5/8, my+mp_h-1], fill=C(MP_FILL_NEW))
f_bn = ImageFont.truetype(FONT, 11)
_btxt = "90/150 · 盾 30 · 蓝 5/8"
_bw = d.textlength(_btxt, font=f_bn)
_bx0 = ox - _bw/2 - 7
_by0 = py0 + hh + 1 + mp_h + 5
d.rounded_rectangle([_bx0, _by0, _bx0+_bw+14, _by0+20], 4, fill=(10, 12, 16, 220), outline=(70, 76, 86), width=1)
d.text((_bx0+7, _by0+3), _btxt, font=f_bn, fill=(235, 238, 242))
d.text((4*PANEL_W+14, 54), "敌方红填充 + 金框；Boss 战信息优先，数值常驻", font=f_sub, fill=(130, 200, 150))

img = img.resize((img.width*S, img.height*S), Image.NEAREST)
img.save(r"D:\game-01\docs\mockup_bar_group.png")
print("saved", img.size)

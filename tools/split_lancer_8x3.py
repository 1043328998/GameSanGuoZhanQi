# -*- coding: utf-8 -*-
"""把 recombined_8x3_31x46_248x138.png（8列×3行，31×46/帧）切成 lancer 动画条带。

行含义（放大逐帧确认）：row0=朝下步行，row1=朝左步行，row2=朝上步行，各 8 帧完整步态；
朝右由 unit.gd 的回退链自动翻转，这里也直接生成翻转副本。
unit.gd 按"条带高度=帧边长"切方形帧，31×46 必须横向补透明成 46×46。
无独立待机行：取每行双腿并拢的站姿帧（down=f6, left=f7, up=f7）复制 2 帧合成待机。
"""
from PIL import Image
import os

SRC = r"D:\game-01\assets\characters\src\recombined_8x3_31x46_248x138.png"
SRC_V1 = r"D:\game-01\assets\characters\src\recombined_8x3_v1_31x46_248x138.png"  # v1 版式：含 left/up 站姿帧
OUT = r"D:\game-01\assets\characters\lancer"
FW, FH = 31, 46          # 源帧尺寸
S = 46                   # 补方形后的帧边长（=条带高度）
ROWS = {0: "down", 1: "left", 2: "up"}
# v2 图（2026-11-03 修订）问题记录：
#   row1 f6/f7 被改成背面站姿（非朝左），row2 f5-f7 为空白格（导出丢失）；
#   故 idle_left / idle_up 回退取 v1 图的站姿帧（left=r1f7 侧面站、up=r2f7 背面站），
#   若后续补交正确站姿帧，改 IDLE_FRAME 即可。row2 行走只有 f0-4，move_up 取 5 帧。
MOVE_COUNT = {0: 8, 1: 8, 2: 5}

img = Image.open(SRC).convert("RGBA")
img_v1 = Image.open(SRC_V1).convert("RGBA")
assert img.size == (248, 138) and img_v1.size == (248, 138)


def frame_at(sheet: Image.Image, r: int, c: int) -> Image.Image:
    return pad_frame(sheet.crop((c * FW, r * FH, (c + 1) * FW, (r + 1) * FH)))


# 待机帧来源表：方向 -> (sheet, 行, 列)
IDLE_FRAME = {
    "down": (img, 0, 6),      # v2 row0 f6：正面站姿
    "left": (img_v1, 1, 7),   # v1 row1 f7：侧面站姿（v2 该位被改成背面）
    "up":   (img_v1, 2, 7),   # v1 row2 f7：背面站姿（v2 该格空白）
}


def pad_frame(crop: Image.Image) -> Image.Image:
    """31×46 → 46×46，水平居中、脚底贴底。"""
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    canvas.paste(crop, ((S - FW) // 2, 0))
    return canvas


def strip(frames) -> Image.Image:
    out = Image.new("RGBA", (S * len(frames), S), (0, 0, 0, 0))
    for i, f in enumerate(frames):
        out.paste(f, (i * S, 0))
    return out


def flip_strip(src_strip: Image.Image, count: int) -> Image.Image:
    """整带镜像：逐帧水平翻转、保持帧序（相位不变）。"""
    out = Image.new("RGBA", (S * count, S), (0, 0, 0, 0))
    for i in range(count):
        f = src_strip.crop((i * S, 0, (i + 1) * S, S)).transpose(Image.FLIP_LEFT_RIGHT)
        out.paste(f, (i * S, 0))
    return out


for r, d in ROWS.items():
    frames = [pad_frame(img.crop((c * FW, r * FH, (c + 1) * FW, (r + 1) * FH))) for c in range(8)]
    mc = MOVE_COUNT[r]
    move = strip(frames[:mc])
    move.save(os.path.join(OUT, f"move_{d}.png"))
    sh, rr, cc = IDLE_FRAME[d]
    idle = strip([frame_at(sh, rr, cc)] * 2)
    idle.save(os.path.join(OUT, f"idle_{d}.png"))
    if d == "left":
        flip_strip(move, mc).save(os.path.join(OUT, "move_right.png"))
        flip_strip(idle, 2).save(os.path.join(OUT, "idle_right.png"))
    print(f"row{r} -> {d}: move {mc}f, idle from {'v1' if sh is img_v1 else 'v2'} r{rr}f{cc} x2")

# 待机降帧（默认 8fps 对静态站姿无意义，留 3fps 给后续换真待机帧）
with open(os.path.join(OUT, "anim.json"), "w", encoding="utf-8") as f:
    f.write('{\n  "idle": { "fps": 3, "loop": true }\n}\n')
print("anim.json written")

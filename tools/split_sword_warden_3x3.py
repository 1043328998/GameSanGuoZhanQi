# -*- coding: utf-8 -*-
"""把 recombined_3x3_128x256_384x768.png（3列×3行，128×256/帧）切成 sword_warden（剑卫）动画条带。

源图体检结论（2026-11-04，见 docs/序列帧导入管线指南.md 第三节）：
  row0=正面(down)、row1=朝左侧面(left)、row2=背面(up)，方向全部正确、无空白格；
  每行 = 2 帧走姿 + 行尾 1 帧站姿（"走几步定住"），移动只取前 2 帧（坑②），
  站姿帧复制 2 帧合成待机（同 lancer 做法），anim.json 把 idle 降到 3fps。

与 lancer 不同的处理：源帧 128×256 空白过多（角色仅占 172/256 高），
直接补成 256×256 会让单位比别的兵种小 ~1/3。
故先按全帧并集内容包围盒统一裁切（x[6,123] y[62,233]，见脚本 CROP），
再水平居中补方形为 176×176（角色占满帧高，与 lancer 的"角色充满帧"约定一致，
帧中心即单位锚点，AnimatedSprite2D 默认居中，无需 offset）。
"""
from PIL import Image
import os
import shutil

SRC = r"D:\game-01\assets\characters\src\recombined_3x3_128x256_384x768.png"
OUT = r"D:\game-01\assets\characters\sword_warden"
BACKUP = r"D:\game-01\assets\characters\src\sword_warden_backup_20261104"
FW, FH = 128, 256          # 源帧尺寸
CROP = (2, 60, 126, 236)   # 全帧并集内容包围盒 + 4px 边距（固定裁剪，保持各帧对齐）
CW, CH = CROP[2] - CROP[0], CROP[3] - CROP[1]  # 124 x 176
S = 176                    # 补方形后的帧边长（=条带高度）
ROWS = {0: "down", 1: "left", 2: "up"}
MOVE_COUNT = {0: 2, 1: 2, 2: 2}   # 每行取前 2 走姿帧；行尾站姿帧剔除（防移动循环顿挫）
IDLE_COL = 2                      # 每行第 3 帧为站姿，作待机帧来源

img = Image.open(SRC).convert("RGBA")
assert img.size == (384, 768), f"unexpected size {img.size}"


def frame_at(sheet: Image.Image, r: int, c: int) -> Image.Image:
    """裁出源帧 → 固定矩形裁切 → 水平居中补成 S×S 方形（脚底贴底边）。"""
    crop = sheet.crop((c * FW + CROP[0], r * FH + CROP[1],
                       c * FW + CROP[2], r * FH + CROP[3]))
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    canvas.paste(crop, ((S - CW) // 2, 0))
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


# 备份现有占位条带（坑⑥：占位色块图，判断过——均为 255~770 字节色块）
if not os.path.isdir(BACKUP) and os.path.isdir(OUT):
    shutil.copytree(OUT, BACKUP, ignore=shutil.ignore_patterns("*.import"))
    print(f"backup -> {BACKUP}")

os.makedirs(OUT, exist_ok=True)

for r, d in ROWS.items():
    frames = [frame_at(img, r, c) for c in range(3)]
    mc = MOVE_COUNT[r]
    move = strip(frames[:mc])
    move.save(os.path.join(OUT, f"move_{d}.png"))
    idle = strip([frames[IDLE_COL]] * 2)
    idle.save(os.path.join(OUT, f"idle_{d}.png"))
    if d == "left":
        flip_strip(move, mc).save(os.path.join(OUT, "move_right.png"))
        flip_strip(idle, 2).save(os.path.join(OUT, "idle_right.png"))
    print(f"row{r} -> {d}: move {mc}f, idle r{r}f{IDLE_COL} x2")

# 只覆盖 idle/move 四条 + right 镜像两条；attack/cast/hit/death 占位条带保持原样
# （引擎按动作独立装载，缺真帧的动作继续用占位图，永不破图）
with open(os.path.join(OUT, "anim.json"), "w", encoding="utf-8") as f:
    f.write('{\n  "idle": { "fps": 3, "loop": true }\n}\n')
print("anim.json written")

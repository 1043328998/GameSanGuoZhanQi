# -*- coding: utf-8 -*-
"""把 recombined_3x3_128x256_384x768_bow_soldier.png（3列×3行，128×256/帧）切成 bow_soldier（弓兵）动画条带。

注意：兵种中文名"弓兵"对应 class id = bow_soldier（data/classes.json），
不是 archer（那是"弓手"，另一个兵种）——2026-11-04 第一版误导入 archer/，已迁移纠正。

源图体检结论（2026-11-04）：
  row0=正面(down)、row1=朝左侧面(left)、row2=背面(up)，走姿行方向全部正确、无空白格；
  每行 = 2 帧走姿 + 行尾 1 帧站姿，移动只取前 2 帧（坑②），
  站姿帧复制 2 帧合成待机（同 lancer/sword_warden 做法），anim.json 把 idle 降到 3fps。

2026-11-05 修正（坑④ 复现：站姿帧方向画错，且"目检全对"漏检了行尾站姿帧）：
  源图第 3 列站姿帧实际内容为 [正面, 背面, 3/4朝右]，正确应为 [正面, 朝左侧面, 背面]——
  背面帧错放进行1（left），3/4 朝右战斗姿态错放进行2（up）。
  后果：idle_left/idle_right 显示背面（左右攻击后待机背对目标）、idle_up 不是背面。
  修复：换帧而非重画——idle_up 取 r1c2（背面），idle_left 取 r2c2 水平翻转（3/4 朝左），
  idle_right 保持"翻转 idle_left"得到 r2c2 原图（3/4 朝右）。走姿帧不受影响。

裁切：源帧 128×256 空白过多（角色仅占 173/256 高），按全帧并集内容包围盒
x[8,125] y[62,234] 加 2px 边距统一裁成 122×176（保持各帧对齐），
再水平居中补方形为 176×176——与 sword_warden 同帧边长，视觉大小一致。
"""
from PIL import Image
import os
import shutil

SRC = r"D:\game-01\assets\characters\src\recombined_3x3_128x256_384x768_bow_soldier.png"
OUT = r"D:\game-01\assets\characters\bow_soldier"
BACKUP = r"D:\game-01\assets\characters\src\bow_soldier_backup_20261104"
FW, FH = 128, 256          # 源帧尺寸
CROP = (6, 60, 128, 236)   # 全帧并集内容包围盒 + 2px 边距（固定裁剪，保持各帧对齐）
CW, CH = CROP[2] - CROP[0], CROP[3] - CROP[1]  # 122 x 176
S = 176                    # 补方形后的帧边长（=条带高度），与 sword_warden 一致
ROWS = {0: "down", 1: "left", 2: "up"}
MOVE_COUNT = {0: 2, 1: 2, 2: 2}   # 每行取前 2 走姿帧；行尾站姿帧剔除（防移动循环顿挫）
# 待机帧来源（2026-11-05 修正：源图行尾站姿帧错行，见文件头说明）
#   行 -> (源行, 源列, 是否水平翻转)；right 仍由 left 镜像得出，不在此表
IDLE_SRC = {
    0: (0, 2, False),   # down ← r0c2 正面（不变）
    1: (2, 2, True),    # left ← r2c2（3/4 朝右）翻转 = 3/4 朝左
    2: (1, 2, False),   # up   ← r1c2 背面（错放在 left 行的那帧，正是 up 该用的）
}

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


# 备份现有占位条带（坑⑥：均为 255~770 字节色块）
if not os.path.isdir(BACKUP) and os.path.isdir(OUT):
    shutil.copytree(OUT, BACKUP, ignore=shutil.ignore_patterns("*.import"))
    print(f"backup -> {BACKUP}")

os.makedirs(OUT, exist_ok=True)

for r, d in ROWS.items():
    frames = [frame_at(img, r, c) for c in range(3)]
    mc = MOVE_COUNT[r]
    move = strip(frames[:mc])
    move.save(os.path.join(OUT, f"move_{d}.png"))
    sr, sc, sflip = IDLE_SRC[r]
    idle_frame = frame_at(img, sr, sc)
    if sflip:
        idle_frame = idle_frame.transpose(Image.FLIP_LEFT_RIGHT)
    idle = strip([idle_frame] * 2)
    idle.save(os.path.join(OUT, f"idle_{d}.png"))
    if d == "left":
        flip_strip(move, mc).save(os.path.join(OUT, "move_right.png"))
        flip_strip(idle, 2).save(os.path.join(OUT, "idle_right.png"))
    print(f"row{r} -> {d}: move {mc}f, idle r{sr}f{sc}{'(flip)' if sflip else ''} x2")

# 只覆盖 idle/move 四条 + right 镜像两条；attack/cast/hit/death 占位条带保持原样
# （引擎按动作独立装载，缺真帧的动作继续用占位图，永不破图）
with open(os.path.join(OUT, "anim.json"), "w", encoding="utf-8") as f:
    f.write('{\n  "idle": { "fps": 3, "loop": true }\n}\n')
print("anim.json written")

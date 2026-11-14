# -*- coding: utf-8 -*-
"""把 recombined_3x3_128x256_384x768_tactician.png（3列×3行，128×256/帧）切成 tactician（策士）动画条带。

兵种核对：策士 = tactician（data/classes.json）；谋士 = counselor，勿混（2026-11-04 弓兵教训）。

源图体检结论（2026-11-04）：
  row0=正面(down)、row1=朝左侧面(left)、row2=背面(up)，走姿帧方向全对、无空白格；
  每行 = 2 帧走姿 + 行尾 1 帧站姿，移动只取前 2 帧（坑②）。

**坑④复发——行尾站姿帧方向画错（与 lancer v2 同款问题，只能目检发现）：**
  r1f2 画成了背面站姿（left 行需要侧面），r2f2 画成了正面站姿（up 行需要背面）。
  处理：
  - idle_down 取 r0f2（正面站姿，正确）；
  - idle_up   取 r1f2（它本是背面站姿，只是画错了行——将错就错，方向是对的）；
  - idle_left 无正确侧面站姿帧，暂取 r1f0 走姿首帧顶替 ×2；
  - r2f2 弃用。若后续补交正确侧面站姿帧，改 IDLE_FRAME["left"] 即可。

裁切：源帧 128×256 空白过多（角色仅占 164/256 高），按全帧并集内容包围盒
x[20,119] y[68,231] 加 2px 边距统一裁成 104×168，再补方形 176×176
（与 sword_warden/bow_soldier 同帧边长；CH<S 时垂直向下贴底，保持脚底贴底边）。
"""
from PIL import Image
import os
import shutil

SRC = r"D:\game-01\assets\characters\src\recombined_3x3_128x256_384x768_tactician.png"
OUT = r"D:\game-01\assets\characters\tactician"
BACKUP = r"D:\game-01\assets\characters\src\tactician_backup_20261104"
FW, FH = 128, 256          # 源帧尺寸
CROP = (18, 66, 122, 234)  # 全帧并集内容包围盒 + 2px 边距（固定裁剪，保持各帧对齐）
CW, CH = CROP[2] - CROP[0], CROP[3] - CROP[1]  # 104 x 168
S = 176                    # 补方形后的帧边长（=条带高度），与 sword_warden/bow_soldier 一致
ROWS = {0: "down", 1: "left", 2: "up"}
MOVE_COUNT = {0: 2, 1: 2, 2: 2}   # 每行取前 2 走姿帧；行尾站姿帧剔除（防移动循环顿挫）

# 待机帧来源表：方向 -> (行, 列)——坑④处理见 docstring
IDLE_FRAME = {
    "down": (0, 2),   # r0f2：正面站姿（正确）
    "up":   (1, 2),   # r1f2：实为背面站姿，恰为 up 所需（原行画错，将错就错）
    "left": (1, 0),   # 无侧面站姿帧，r1f0 走姿首帧暂顶（补交正确帧后改这里）
}

img = Image.open(SRC).convert("RGBA")
assert img.size == (384, 768), f"unexpected size {img.size}"


def frame_at(sheet: Image.Image, r: int, c: int) -> Image.Image:
    """裁出源帧 → 固定矩形裁切 → 水平居中、脚底贴底补成 S×S 方形。"""
    crop = sheet.crop((c * FW + CROP[0], r * FH + CROP[1],
                       c * FW + CROP[2], r * FH + CROP[3]))
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    canvas.paste(crop, ((S - CW) // 2, S - CH))  # CH<=S 时向下贴底，脚底贴底边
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
    ir, ic = IDLE_FRAME[d]
    idle_src = frame_at(img, ir, ic)
    idle = strip([idle_src] * 2)
    idle.save(os.path.join(OUT, f"idle_{d}.png"))
    if d == "left":
        flip_strip(move, mc).save(os.path.join(OUT, "move_right.png"))
        flip_strip(idle, 2).save(os.path.join(OUT, "idle_right.png"))
    print(f"row{r} -> {d}: move {mc}f, idle r{ir}f{ic} x2")

# 只覆盖 idle/move 四条 + right 镜像两条；attack/cast/hit/death 占位条带保持原样
# （引擎按动作独立装载，缺真帧的动作继续用占位图，永不破图）
with open(os.path.join(OUT, "anim.json"), "w", encoding="utf-8") as f:
    f.write('{\n  "idle": { "fps": 3, "loop": true }\n}\n')
print("anim.json written")

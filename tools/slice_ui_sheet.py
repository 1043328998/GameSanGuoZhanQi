# -*- coding: utf-8 -*-
"""把 assets/ui/ 下的综合 UI 资源表切成独立 PNG，并生成 data/ui_atlas.json。

用法: python tools/slice_ui_sheet.py
输出:
  assets/ui/_sliced/<name>.png   切出的单件（RGBA，保留透明）
  data/ui_atlas.json             每件在资源表中的来源矩形 + 尺寸（9-patch 边距待命名后补）
流程: 透明底 -> alpha 阈值 -> 小核闭运算弥合内部裂缝 -> 连通域 -> 按行排序 -> 裁切。
"""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHEET = os.path.join(ROOT, "assets", "ui", "ui_sheet_master.png")
OUT_DIR = os.path.join(ROOT, "assets", "ui", "_sliced")
ATLAS = os.path.join(ROOT, "data", "ui_atlas.json")
COLLAGE = os.path.join(ROOT, "assets", "ui", "_sliced_preview.png")
PAD = 2  # 裁切留白，防边缘半透明毛刺被切掉

# 按行序 + 视觉顺序给出的临时命名；用户确认用途后可整体改名
NAMES = [
    "e01_panel_sq_blue",        # 大方框+蓝灰内底（左上）
    "e02_bar_iconslot",         # 长条+左侧图标槽
    "e03_panel_wide_plank",     # 宽木板纹面板
    "e04_frame_sq_small",       # 小方框
    "e05_frame_sq_ornate",      # 方框（繁复角饰）
    "e06_frame_wide_ornate",    # 宽矩形框
    "e07_slot_sq_a",            # 小方槽 a
    "e08_slot_sq_b",            # 小方槽 b
    "e09_banner_cloud",         # 带祥云纹横幅
    "e10_slot_sq_small",        # 小方槽
    "e11_strip_slots6_a",       # 6 格槽条 a
    "e12_bar_dragon_a",         # 龙首端长条 a
    "e13_bar_dragon_b",         # 龙首端长条 b
    "e14_bar_dragon_c",         # 龙首端长条 c
    "e15_panel_vertical_tall",  # 竖长木板面板（竹节立柱）
    "e16_bar_input",            # 细长输入条
    "e17_banner_cornercloud",   # 大角云纹长横幅
    "e18_frame_rect",           # 矩形框（上角饰）
    "e19_btn_a_1",              # 按钮列A 状态1
    "e20_btn_b_1",              # 按钮列B 状态1
    "e21_panel_pillar_header",  # 立柱+顶签宽面板
    "e22_panel_sq_blue_small",  # 方框+蓝灰内底（小）
    "e23_portrait_circle",      # 圆形头像框（含下方铭牌）
    "e24_btn_a_2",              # 按钮列A 状态2
    "e25_btn_b_2",              # 按钮列B 状态2
    "e26_btn_a_3",              # 按钮列A 状态3
    "e27_btn_b_3",              # 按钮列B 状态3
    "e28_strip_slots6_b",       # 6 格槽条 b
    "e29_btn_a_4",              # 按钮列A 状态4
    "e30_btn_b_4",              # 按钮列B 状态4
]


def detect_boxes(img: Image.Image):
    a = np.array(img)
    mask = a[..., 3] > 10
    closed = ndimage.binary_closing(mask, structure=np.ones((5, 5)))
    lab, _ = ndimage.label(closed)
    boxes = []
    for i, sl in enumerate(ndimage.find_objects(lab)):
        if sl is None:
            continue
        ys, xs = sl
        area = int((lab[sl] == i + 1).sum())
        if area < 500:
            continue
        boxes.append([xs.start, ys.start, xs.stop, ys.stop])
    boxes.sort(key=lambda b: (b[1] // 300, b[0]))
    return boxes


def main():
    img = Image.open(SHEET).convert("RGBA")
    boxes = detect_boxes(img)
    if len(boxes) != len(NAMES):
        print(f"[warn] 检测到 {len(boxes)} 个元素，与命名表 {len(NAMES)} 不一致，请人工核对", file=sys.stderr)

    os.makedirs(OUT_DIR, exist_ok=True)
    atlas = {}
    thumbs = []
    for idx, (box, name) in enumerate(zip(boxes, NAMES)):
        x0, y0, x1, y1 = box
        cx0, cy0 = max(0, x0 - PAD), max(0, y0 - PAD)
        cx1, cy1 = min(img.width, x1 + PAD), min(img.height, y1 + PAD)
        crop = img.crop((cx0, cy0, cx1, cy1))
        crop.save(os.path.join(OUT_DIR, f"{name}.png"))
        atlas[name] = {
            "sheet": os.path.relpath(SHEET, ROOT).replace("\\", "/"),
            "rect": [x0, y0, x1, y1],       # 原图坐标（未含 PAD）
            "size": [cx1 - cx0, cy1 - cy0],
            "file": f"assets/ui/_sliced/{name}.png",
            "nine_patch": None,              # 待命名后填 [l, t, r, b]
            "usage": None,                   # 待用户标注
        }
        print(f"[{idx+1:02d}] {name:26s} rect={box} size={cx1-cx0}x{cy1-cy0}")
        thumbs.append((name, crop))

    with open(ATLAS, "w", encoding="utf-8") as f:
        json.dump({"generated_by": "tools/slice_ui_sheet.py", "elements": atlas},
                  f, ensure_ascii=False, indent=2)

    # 拼图核对：每件缩到最长边 320，网格排布 + 序号标注
    cell, cols = 340, 5
    rows = (len(thumbs) + cols - 1) // cols
    collage = Image.new("RGB", (cols * cell, rows * (cell + 18)), (24, 24, 28))
    draw = ImageDraw.Draw(collage)
    for i, (name, crop) in enumerate(thumbs):
        t = crop.copy()
        t.thumbnail((cell - 12, cell - 12), Image.LANCZOS)
        cx, cy = (i % cols) * cell, (i // cols) * (cell + 18)
        collage.paste(t, (cx + (cell - t.width) // 2, cy + 6 + (cell - 12 - t.height) // 2), t)
        draw.text((cx + 6, cy + cell + 2), f"{i+1:02d} {name}", fill=(220, 220, 220))
    collage.save(COLLAGE)
    print(f"\nsliced {len(thumbs)} -> {os.path.relpath(OUT_DIR, ROOT)}")
    print(f"atlas -> {os.path.relpath(ATLAS, ROOT)}")
    print(f"collage -> {os.path.relpath(COLLAGE, ROOT)}")


if __name__ == "__main__":
    main()

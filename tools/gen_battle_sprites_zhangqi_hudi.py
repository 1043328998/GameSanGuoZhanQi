# -*- coding: utf-8 -*-
"""为 zhangqi / hudi 生成战场静态贴图 assets/characters/<id>_down.png。

惯例（见 light_cavalry_down.png 等）：RGBA、按透明通道裁边、最长边约 120px，
游戏端按最长边等比缩放到格子目标边长，朝向缺失方向自动回退 _down。
源图用上一轮复制进工作区 _staging 的副本，不动桌面原图。
"""
from pathlib import Path

from PIL import Image

STAGING = Path(r"D:\game-01\_staging")
OUT = Path(r"D:\game-01\assets\characters")

MAX_SIDE = 120  # 对齐现有静态贴图量级（58~87px 原图，120 给缩放留余量）

JOBS = [
    ("大将军·张奇.png", "zhangqi_down.png"),
    ("左将军·胡敌.png", "hudi_down.png"),
]

for src_name, out_name in JOBS:
    im = Image.open(STAGING / src_name).convert("RGBA")
    bbox = im.getchannel("A").getbbox()
    if bbox:
        im = im.crop(bbox)
    w, h = im.size
    scale = MAX_SIDE / max(w, h)
    if scale < 1.0:
        im = im.resize((max(1, round(w * scale)), max(1, round(h * scale))), Image.LANCZOS)
    out_path = OUT / out_name
    im.save(out_path, "PNG")
    print(f"{src_name} -> {out_name}: crop {bbox}, 最终 {im.size}")

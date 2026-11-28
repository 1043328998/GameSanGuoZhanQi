# -*- coding: utf-8 -*-
"""把 大将军·张奇 / 左将军·胡敌 的单位形象缩放为 64x64 并落盘到 assets/portraits/。

原图在桌面（工作区外），先复制到工作区 _staging 再处理，不改动原图。
"""
import shutil
from pathlib import Path

from PIL import Image

SRC = Path(r"C:\Users\10433\Desktop\美术资源")
STAGING = Path(r"D:\game-01\_staging")
OUT = Path(r"D:\game-01\assets\portraits")

FILES = ["大将军·张奇.png", "左将军·胡敌.png"]

STAGING.mkdir(exist_ok=True)

for name in FILES:
    src = SRC / name
    staged = STAGING / name
    shutil.copy2(src, staged)          # 复制进工作区，后续只操作副本
    im = Image.open(staged).convert("RGBA")
    im = im.resize((64, 64), Image.LANCZOS)
    out_path = OUT / name
    im.save(out_path, "PNG")
    print(f"{name}: {Image.open(src).size} -> {im.size}  -> {out_path}")

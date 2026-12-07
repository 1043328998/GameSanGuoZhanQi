# -*- coding: utf-8 -*-
"""flat_normal.py — 平法线图（全蓝 128,128,255 = 无起伏）生成，零第三方依赖。

用途：占位期给占位图配"平法线"，让光照管线从第一天就能跑通（有 shader/光源，
但法线平坦 → 不改变底图明暗），正式图到位后由 gen_normal_maps.gd 的 Sobel 法线覆盖。

用 Python 标准库手写 PNG（zlib + struct），不依赖 PIL（本环境 PIL 不可用）。
适用小图（占位 32×32 / 条带 ≤128px）；大图走 Godot 生成器。
"""
import struct
import zlib
from pathlib import Path


def write_flat_normal_png(path: Path, width: int, height: int, rgb=(128, 128, 255)) -> None:
    """写一张纯色 RGB PNG（无 alpha）。平法线切线空间 (0,0,1) → (128,128,255)。"""
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)  # 8bit RGB
    row = bytes(rgb) * width
    raw = (b"\x00" + row) * height  # 每行 filter=0
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", ihdr)
           + chunk(b"IDAT", zlib.compress(raw, 9))
           + chunk(b"IEND", b""))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)

# -*- coding: utf-8 -*-
"""解析 Godot pck 文件头，列出打包条目，统计 assets 下的贴图是否都在包里"""
import struct, sys, os
from collections import Counter

pck = sys.argv[1] if len(sys.argv) > 1 else r"D:\game-01-web-export\index.pck"
f = open(pck, "rb")

magic = f.read(4)
assert magic == b"GDPC", f"不是pck文件: {magic}"
pack_ver = struct.unpack("<I", f.read(4))[0]
major, minor = struct.unpack("<2H", f.read(4))  # u16 + u16
patch = struct.unpack("<I", f.read(4))[0]
flags, file_base = struct.unpack("<IQ", f.read(12))
f.read(64)  # reserved
file_count = struct.unpack("<I", f.read(4))[0]
print(f"引擎版本: {major}.{minor}.{patch}  文件数: {file_count}")

entries = []
for _ in range(file_count):
    plen = struct.unpack("<I", f.read(4))[0]
    is64 = bool(plen & 0x80000000)
    plen &= 0x7FFFFFFF
    path = f.read(plen).decode("utf-8")
    if is64:
        offset, size = struct.unpack("<2Q", f.read(16))
    else:
        offset, size = struct.unpack("<2I", f.read(8))
    md5 = f.read(16) if (flags & 1) else b""
    entries.append((path, offset, size))

exts = Counter()
zero = []
assets_ctex = 0
assets_ctex_bytes = 0
samples = []
for path, off, size in entries:
    ext = os.path.splitext(path)[1].lower() or "(无扩展)"
    exts[ext] += 1
    if size == 0 and ext in (".ctex", ".png", ".jpg", ".svg"):
        zero.append(path)
    if "/assets/" in path and ext == ".ctex":
        assets_ctex += 1
        assets_ctex_bytes += size
        if len(samples) < 5:
            samples.append((path, size))

print("\n=== 按类型统计 ===")
for ext, n in exts.most_common(12):
    print(f"{ext:10} x{n}")

print(f"\nassets 下的 .ctex 导入贴图: {assets_ctex} 个, 共 {assets_ctex_bytes/1048576:.1f} MB")
print("\n=== 抽样 ===")
for p, s in samples:
    print(f"{s/1024:8.0f} KB  {p}")
print(f"\n=== 零字节贴图: {len(zero)} 个 ===")
for p in zero[:10]:
    print(" ", p)

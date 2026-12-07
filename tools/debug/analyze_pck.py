# 一次性诊断：从嵌入 PCK 的 Game01.exe 解析资源清单并统计体积
import struct, sys, os
from collections import defaultdict

EXE = r"D:\Game-序幕之战-pc\Game01.exe"
with open(EXE, "rb") as f:
    data = f.read()

# 定位 PCK：遍历所有 GDSC/GDPC 候选，验证结构合法性
def try_gdpc(pos):
    """从 pos 解析 PCK 头，合法返回元组，否则 None"""
    try:
        p = pos + 4
        ver = struct.unpack_from("<I", data, p)[0]; p += 4
        if ver not in (1, 2):
            return None
        maj, mn, pat = struct.unpack_from("<III", data, p); p += 12
        if not (3 <= maj <= 5 and mn < 100 and pat < 100):
            return None
        p += 4  # flags
        p += 8  # file_base
        cnt = struct.unpack_from("<I", data, p)[0]
        if not (0 < cnt < 200000):
            return None
        return (ver, maj, mn, pat, cnt)
    except struct.error:
        return None

pck_start = None
info = None
# 1) 从 GDSC 尾部标记找
i = -1
while True:
    i = data.find(b"GDSC", i + 1)
    if i < 0:
        break
    if i + 16 > len(data):
        continue
    ofs = struct.unpack_from("<Q", data, i + 8)[0]
    if ofs < len(data) - 16 and data[ofs:ofs+4] == b"GDPC":
        r = try_gdpc(ofs)
        if r:
            pck_start, info = ofs, r
            break
# 2) 直接找 GDPC
if pck_start is None:
    i = -1
    while True:
        i = data.find(b"GDPC", i + 1)
        if i < 0:
            break
        r = try_gdpc(i)
        if r:
            pck_start, info = i, r
            break

assert pck_start is not None, "未能定位 PCK"
pack_ver, ver_maj, ver_min, ver_pat, file_count = info
print(f"PCK 起始偏移: {pck_start} ({pck_start*100.0/len(data):.1f}% 处), PCK v{pack_ver}, 引擎 {ver_maj}.{ver_min}.{ver_pat}, 文件数: {file_count}")

pos = pck_start
def u32():
    global pos
    v = struct.unpack_from("<I", data, pos)[0]; pos += 4; return v
def u64():
    global pos
    v = struct.unpack_from("<Q", data, pos)[0]; pos += 8; return v

magic = data[pos:pos+4]; pos += 4
pack_ver = u32()
ver_maj, ver_min, ver_pat = u32(), u32(), u32()
flags = u32() if pack_ver >= 2 else 0
file_base = u64() if pack_ver >= 2 else pck_start
file_count = u32()

entries = []
by_ext = defaultdict(lambda: [0, 0])
by_dir = defaultdict(lambda: [0, 0])
total = 0
for i in range(file_count):
    plen = u32()
    path = data[pos:pos+plen].decode("utf-8", "replace"); pos += plen
    offset = u64() + file_base
    size = u64()
    pos += 16  # md5
    if pack_ver >= 2:
        pos += 4  # flags
    entries.append((path, size))
    ext = os.path.splitext(path)[1].lower() or "(无)"
    by_ext[ext][0] += size; by_ext[ext][1] += 1
    d = "/".join(path.split("/")[1:3])
    by_dir[d][0] += size; by_dir[d][1] += 1
    total += size

def human(n):
    for u in ("B", "KB", "MB", "GB"):
        if n < 1024 or u == "GB":
            return f"{n:.2f}{u}"
        n /= 1024

print(f"\n资源总量(原始未压缩): {human(total)} ({total} bytes)")
print(f"exe 实际大小: {human(os.path.getsize(EXE))}")

print("\n== 按扩展名 ==")
for ext, (sz, cnt) in sorted(by_ext.items(), key=lambda x: -x[1][0]):
    print(f"  {ext:14s} {human(sz):>10s}  {cnt:5d} 个  {sz*100/total:5.1f}%")

print("\n== 按目录(res:// 前两段) ==")
for d, (sz, cnt) in sorted(by_dir.items(), key=lambda x: -x[1][0]):
    print(f"  {d:30s} {human(sz):>10s}  {cnt:5d} 个  {sz*100/total:5.1f}%")

print("\n== 最大的 30 个资源 ==")
for path, size in sorted(entries, key=lambda x: -x[1])[:30]:
    print(f"  {human(size):>10s}  {path}")

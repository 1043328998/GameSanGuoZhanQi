# 一次性诊断：聚合 pck 文件清单（pck_list.txt：path\tsize）
import os
from collections import defaultdict

rows = []
with open(r"D:\game-01-external\pck_list.txt", encoding="utf-8") as f:
    for line in f:
        line = line.rstrip("\n")
        if "\t" not in line or line.startswith("[") or line.startswith("Godot"):
            continue
        p, sz = line.rsplit("\t", 1)
        try:
            rows.append((p, int(sz)))
        except ValueError:
            pass

def human(n):
    for u in ("B", "KB", "MB", "GB"):
        if n < 1024 or u == "GB":
            return f"{n:.2f}{u}"
        n /= 1024

total = sum(s for _, s in rows)
print(f"包内文件 {len(rows)} 个，总 {human(total)} ({total} bytes)")

by_ext = defaultdict(lambda: [0, 0])
by_dir = defaultdict(lambda: [0, 0])
for p, s in rows:
    ext = os.path.splitext(p)[1].lower() or "(无)"
    by_ext[ext][0] += s; by_ext[ext][1] += 1
    parts = p.split("/")
    d = "/".join(parts[1:3]) if len(parts) > 2 else parts[1]
    by_dir[d][0] += s; by_dir[d][1] += 1

print("\n== 按扩展名 ==")
for ext, (sz, cnt) in sorted(by_ext.items(), key=lambda x: -x[1][0]):
    print(f"  {ext:14s} {human(sz):>10s}  {cnt:5d} 个  {sz*100/total:5.1f}%")

print("\n== 按目录 ==")
for d, (sz, cnt) in sorted(by_dir.items(), key=lambda x: -x[1][0]):
    print(f"  {d:32s} {human(sz):>10s}  {cnt:5d} 个  {sz*100/total:5.1f}%")

print("\n== 最大的 40 个文件 ==")
for p, s in sorted(rows, key=lambda x: -x[1])[:40]:
    print(f"  {human(s):>10s}  {p}")

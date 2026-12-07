# 一次性诊断：分析导出发行包体积构成
import os, sys
from collections import defaultdict

root = r"D:\Game-序幕之战-pc"

def human(n):
    for u in ("B", "KB", "MB", "GB"):
        if n < 1024 or u == "GB":
            return f"{n:.1f}{u}" if u != "B" else f"{n}B"
        n /= 1024

total = 0
by_ext = defaultdict(int)
by_dir = defaultdict(int)
top_files = []

for dirpath, dirnames, filenames in os.walk(root):
    for fn in filenames:
        p = os.path.join(dirpath, fn)
        try:
            sz = os.path.getsize(p)
        except OSError:
            continue
        total += sz
        ext = os.path.splitext(fn)[1].lower() or "(无扩展名)"
        by_ext[ext] += sz
        rel_dir = os.path.relpath(dirpath, root)
        top = rel_dir.split(os.sep)[0] if rel_dir != "." else "(根目录)"
        by_dir[top] += sz
        top_files.append((sz, os.path.relpath(p, root)))

print(f"== 总大小: {human(total)} ({total} bytes)\n")

print("== 按扩展名分布 ==")
for ext, sz in sorted(by_ext.items(), key=lambda x: -x[1]):
    print(f"  {ext:14s} {human(sz):>10s}  {sz*100/total:5.1f}%")

print("\n== 按顶层目录分布 ==")
for d, sz in sorted(by_dir.items(), key=lambda x: -x[1]):
    print(f"  {d:20s} {human(sz):>10s}  {sz*100/total:5.1f}%")

print("\n== 最大的 25 个文件 ==")
for sz, p in sorted(top_files, key=lambda x: -x[0])[:25]:
    print(f"  {human(sz):>10s}  {p}")

# -*- coding: utf-8 -*-
"""把某兵种的 8 条 idle/move 方形条带以 base64 内嵌进 index.html（单文件预览，无外部路径依赖）。
用法：
  python tools/tmp_preview/build_preview.py [条带目录] [帧边长] [标题] [副标题]
  默认：lancer 目录、46px 帧（向后兼容，原调用方式不变）。
切换兵种示例：
  python tools/tmp_preview/build_preview.py D:\\game-01\\assets\\characters\\sword_warden 176 剑卫（sword_warden） "数据源：assets/characters/sword_warden/（由 recombined_3x3_128x256_384x768.png 切条生成）· 176×176 方形帧 · 移动 8fps 循环 / 待机 3fps（anim.json）· 缩放手感与游戏内一致（目标边长 = 64−10 = 54px）"
幂等：直接整段替换 const DATA = {...}; 区块及标题/帧边长常量，可反复执行。
"""
import base64, os, re, sys

ROOT = os.path.dirname(os.path.abspath(__file__))
HTML = os.path.join(ROOT, "index.html")
STRIPS = sys.argv[1] if len(sys.argv) > 1 else r"D:\game-01\assets\characters\lancer"
S = sys.argv[2] if len(sys.argv) > 2 else "46"
TITLE = sys.argv[3] if len(sys.argv) > 3 else "长矛兵（lancer）"
SUB = (sys.argv[4] if len(sys.argv) > 4
       else "数据源：assets/characters/lancer/（由 recombined_8x3_31x46_248x138.png 切条生成）· 46×46 方形帧 · 移动 8fps 循环 / 待机 3fps（anim.json）· 缩放手感与游戏内一致（目标边长 = 64−10 = 54px）")
NAMES = ["idle_down", "idle_up", "idle_left", "idle_right",
         "move_down", "move_up", "move_left", "move_right"]

entries = []
for n in NAMES:
    with open(os.path.join(STRIPS, n + ".png"), "rb") as f:
        b64 = base64.b64encode(f.read()).decode("ascii")
    entries.append(f'{n}:"data:image/png;base64,{b64}"')
block = "const DATA = {\n  " + ",\n  ".join(entries) + "\n};"

with open(HTML, "r", encoding="utf-8") as f:
    html = f.read()

html, n1 = re.subn(r"const DATA = \{.*?\};", block, html, count=1, flags=re.S)
html, n2 = re.subn(r"const FRAME = \d+", f"const FRAME = {S}", html, count=1)
html, n3 = re.subn(r"<title>.*?</title>", f"<title>{TITLE} 序列帧预览</title>", html, count=1, flags=re.S)
html, n4 = re.subn(r"<h1>.*?</h1>", f"<h1>{TITLE} · 四向移动 + 待机 序列帧预览</h1>", html, count=1, flags=re.S)
html, n5 = re.subn(r'<div class="sub">.*?</div>', f'<div class="sub">{SUB}</div>', html, count=1, flags=re.S)
assert n1 == n1 and n1 >= 1 and n2 == 1 and n3 == 1 and n4 == 1 and n5 == 1, (n1, n2, n3, n4, n5)

with open(HTML, "w", encoding="utf-8") as f:
    f.write(html)
print(f"embedded {len(NAMES)} strips from {STRIPS}, FRAME={S}, html size = {os.path.getsize(HTML)} bytes")

# -*- coding: utf-8 -*-
"""把某兵种的 8 条 176px 方形条带拼一张放大对照图逐条目检。
用法：python check_strips.py [条带目录名，默认 sword_warden]
"""
import os
import sys
from PIL import Image

name_id = sys.argv[1] if len(sys.argv) > 1 else "sword_warden"
DIR = rf"D:\game-01\assets\characters\{name_id}"
S = 176
names = ["idle_down", "idle_left", "idle_up", "idle_right",
         "move_down", "move_left", "move_up", "move_right"]
Z = 2
cell_w, cell_h = S * 2 * Z, S * Z
out = Image.new("RGBA", (cell_w * 2, cell_h * 4), (200, 200, 200, 255))
for i, n in enumerate(names):
    st = Image.open(os.path.join(DIR, n + ".png"))
    assert st.size == (S * 2, S), (n, st.size)
    st = st.resize((st.size[0] * Z, st.size[1] * Z), Image.NEAREST)
    out.paste(st, ((i % 2) * cell_w, (i // 2) * cell_h))
out_path = rf"D:\game-01\tools\tmp_preview\{name_id}_strips_check.png"
out.save(out_path)
print("saved", out_path, out.size)

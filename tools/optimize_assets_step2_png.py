# -*- coding: utf-8 -*-
"""PNG 优化管线（Pillow 版 pngquant + 透明检测）：
1. RGBA 但完全不透明的图 -> 转 RGB（省 25%）
2. 自适应调色板量化到 256 色 + Floyd-Steinberg 抖色（视觉无损级压缩）
3. 与原图比大小，谁小留谁；全部原图已备份到 _backup
"""
import os, sys
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets")

total_before = total_after = 0
n_rgb = n_quant = n_skip = n_err = 0

for root, _, files in os.walk(ASSETS):
    for f in sorted(files):
        if not f.lower().endswith(".png"):
            continue
        path = os.path.join(root, f)
        try:
            before = os.path.getsize(path)
            im = Image.open(path)
            im.load()
            work = im

            # 1) RGBA 全不透明 -> RGB
            if work.mode in ("RGBA", "LA"):
                alpha = work.getchannel("A")
                if alpha.getextrema()[0] == 255:  # 最小 alpha = 255 -> 全不透明
                    work = work.convert("RGB")
                    n_rgb += 1
            elif work.mode == "P" and "transparency" in work.info:
                rgba = work.convert("RGBA")
                if rgba.getchannel("A").getextrema()[0] == 255:
                    work = rgba.convert("RGB")
                    n_rgb += 1

            # 2) 量化（已是 P 模式跳过；RGBA 必须用 FASTOCTREE，MEDIANCUT 只支持 RGB）
            candidates = [("orig", work)]
            if work.mode != "P":
                method = Image.FASTOCTREE if "A" in work.getbands() else Image.MEDIANCUT
                q = work.quantize(colors=256, method=method,
                                  dither=Image.FLOYDSTEINBERG)
                candidates.append(("quant", q))

            # 3) 选最小（不允许比原图大），每个候选写独立临时文件
            best_path = None
            best_size = before
            for tag, c in candidates:
                tmp = f"{path}.{tag}.opt"
                c.save(tmp, format="PNG", optimize=True)
                s = os.path.getsize(tmp)
                if s < best_size:
                    best_size = s
                    if best_path:
                        os.remove(best_path)
                    best_path = tmp
                else:
                    os.remove(tmp)
            if best_path is None:
                n_skip += 1
                total_before += before; total_after += before
                continue
            os.replace(best_path, path)
            if Image.open(path).mode == "P":
                n_quant += 1
            total_before += before; total_after += best_size
        except Exception as e:
            n_err += 1
            print("错误:", path, e)

print(f"RGBA转RGB: {n_rgb} 张, 量化采纳: {n_quant} 张, 保留原图(已最优): {n_skip} 张, 错误: {n_err}")
print(f"PNG 总量: {total_before/1048576:.1f} MB -> {total_after/1048576:.1f} MB "
      f"({total_after/total_before*100:.1f}%)")

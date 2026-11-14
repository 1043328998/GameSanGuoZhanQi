# -*- coding: utf-8 -*-
"""
icon_splitter.py — 网格天赋图标批量切割工具

用法:
    python icon_splitter.py <图片路径> [--rows R] [--cols C] [选项]
    不带参数运行时进入交互模式，手动输入图片路径和行列数。

经验固化（2026-11 切 6x6 天赋图踩坑总结）:
    1. 黑底不能只按亮度转透明——原图外围的"法阵环"会把黑底封成孤岛，
       必须做"从图像边缘出发的洪水填充"(binary_propagation)，只清除与
       边缘连通的背景，圆盘内部暗色才能保住。
    2. 每枚图标银环外缘用径向 P95 亮度剖面定位(阈值 235, 回退 200)——
       用均值会被深色圆盘内部骗到，用最大値会被稀疏法阵环骗到。
    3. 圆环分三种: 银盘边缘(致密)、法阵环(稀疏弧线)、装饰本体(盘龙/旋臂)。
       致密/稀疏用角覆盖率区分; 法阵环与装饰本体同色, 只能按连通性处理:
       连通域过滤保留主域+邻接域+高饱和内容域, 其余视为背景环清除。
    4. "圆环即内容"的图标(绿十字盘龙、蜀/吴旗帜、竹叶)会被连通域过滤误伤,
       对这些格子用 --lenient-cells 单独切回宽松模式。
    5. 导出前必须把 alpha=0 的像素 RGB 清零, 否则部分渲染器会显出脏边。
"""

import os
import sys
import argparse

import numpy as np
from PIL import Image
from scipy import ndimage

# ---------------- 参数 ----------------
BLACK_TOL = 48        # 洪水填充: 低于该亮度视为黑底候选
RIM_P95_HI = 235      # 银环外缘定位: P95 亮度高阈值
RIM_P95_LO = 200      # 回退阈值
ZONE_DIM = 60         # 缘外暗于该值直接清除(glow/黑袋)
SAVE_SAT_STRICT = 120 # 严格模式: 饱和度高过该值才可能是内容
SAVE_SAT_LENIENT = 50 # 宽松模式: 饱和度门槛


# ---------------- 第一步: 全局黑底洪水填充 ----------------
def flood_background(rgba_img):
    """从图像边缘洪水填充, 仅清除与边缘连通的近黑背景。
    返回 RGBA 图(背景 alpha=0), 圆盘内部暗色不受影响。"""
    arr = np.array(rgba_img).astype(np.int16)
    rgb = arr[..., :3]
    val = rgb.max(axis=2)

    near_black = val < BLACK_TOL
    edge = np.zeros_like(near_black)
    edge[0, :] = near_black[0, :]
    edge[-1, :] = near_black[-1, :]
    edge[:, 0] = near_black[:, 0]
    edge[:, -1] = near_black[:, -1]
    bg = ndimage.binary_propagation(edge, mask=near_black)

    alpha = np.where(bg, 0, 255).astype(np.uint8)
    alpha = ndimage.minimum_filter(alpha, size=2)
    alpha = np.clip(ndimage.gaussian_filter(alpha.astype(np.float32), 0.6),
                    0, 255).astype(np.uint8)
    return Image.fromarray(np.dstack([rgb.astype(np.uint8), alpha]), "RGBA")


# ---------------- 第二步: 单格处理 ----------------
def process_cell(cell, mode="strict"):
    """处理单个格子: 缘外 glow/法阵环清除, 块状内容保留。
    mode: 'strict'   连通域过滤, 适合普通圆盘图标
          'lenient'  不做过滤, 保留一切高饱和外围装饰"""
    ca = np.array(cell)
    cav = ca[..., :3].max(axis=2).astype(np.float32)
    csat = cav - ca[..., :3].min(axis=2).astype(np.float32)
    caa = ca[..., 3].copy()
    h, w = cav.shape

    # 圆心: 高亮内容 bbox 中心
    ys, xs = np.where(cav > BLACK_TOL)
    if len(xs) == 0:
        return None
    cx, cy = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2

    yy, xx = np.mgrid[0:h, 0:w]
    rr = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2)

    # 银环外缘: P95 剖面, 先高阈值再回退
    prof = np.zeros(125)
    for rad in range(55, 120):
        ring = (rr >= rad - 1) & (rr < rad + 1)
        prof[rad] = np.percentile(cav[ring], 95) if ring.any() else 0
    br = np.where(prof >= RIM_P95_HI)[0]
    if len(br):
        rim_outer = br.max()
    else:
        br = np.where(prof > RIM_P95_LO)[0]
        rim_outer = br.max() if len(br) else 100
    R_cut = min(rim_outer + 2, 116)

    # 第一道环带 (R_cut 之外)
    zone = (rr > R_cut) & (caa > 0)
    kill = zone & (cav < ZONE_DIM)
    zb = zone & (csat > SAVE_SAT_LENIENT)
    thick = ndimage.binary_dilation(ndimage.binary_erosion(zb, iterations=1))
    kill |= zb & ~thick
    caa[kill] = 0

    # 第二道环带 (R_cut+6 之外): 同心法阵环按角覆盖率整环清除
    zone2 = (rr > R_cut + 6) & (caa > 0)
    for rad in range(int(R_cut) + 7, 122):
        ring = (rr >= rad - 1) & (rr < rad + 1)
        n_ring = int(ring.sum())
        if n_ring < 40:
            continue
        if (ring & zone2).sum() / n_ring >= 0.15:
            caa[ring & zone2] = 0

    if mode == "strict":
        # 连通域过滤: 主域 / 与主域相邻(3px)的域 / 高饱和内容域
        lbl, n = ndimage.label(caa > 8, structure=np.ones((3, 3)))
        if n > 1:
            sizes = ndimage.sum(np.ones_like(lbl), lbl, range(1, n + 1))
            main = int(np.argmax(sizes)) + 1
            near_main = ndimage.binary_dilation(lbl == main, iterations=3)
            keep_labels = np.zeros(n + 1, bool)
            keep_labels[main] = True
            for li in range(1, n + 1):
                if li == main:
                    continue
                m = lbl == li
                if (m & near_main).any():
                    keep_labels[li] = True
                    continue
                sat_frac = (m & (csat > SAVE_SAT_STRICT)).sum() / m.sum()
                if sat_frac > 0.35 and m.sum() > 12:
                    keep_labels[li] = True
            caa[~keep_labels[lbl]] = 0

    # 缘外残余按亮度渐隐, 柔化边缘
    keep = (rr > R_cut) & (caa > 0)
    caa = caa.astype(np.float32)
    caa[keep] = np.minimum(caa[keep], 255 * (cav[keep] - 130) / 60.0 + 100)
    caa = np.clip(ndimage.gaussian_filter(caa, 0.5), 0, 255).astype(np.uint8)

    # 透明区 RGB 清零(经验 5)
    out_rgb = ca[..., :3].copy()
    out_rgb[caa == 0] = 0
    return np.dstack([out_rgb, caa])


# ---------------- 第三步: 裁剪 / 画布 / 校验 ----------------
def trim_and_canvas(out_cell, canvas=0):
    """按内容裁剪成正方形, 可选统一画布尺寸。返回 PIL Image。"""
    caa = out_cell[..., 3]
    a8 = np.where(caa > 8)
    if len(a8[0]) == 0:
        return None
    pad = 2
    h, w = caa.shape
    box = (max(a8[1].min() - pad, 0), max(a8[0].min() - pad, 0),
           min(a8[1].max() + pad + 1, w), min(a8[0].max() + pad + 1, h))
    out_cell = out_cell[box[1]:box[3], box[0]:box[2]]
    img = Image.fromarray(out_cell, "RGBA")
    s = max(canvas, img.width, img.height)
    canvas_img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    canvas_img.paste(img, ((s - img.width) // 2, (s - img.height) // 2), img)
    return canvas_img


def make_check_sheet(files, out_path, cell=230):
    """生成棋盘格校验拼图, 直观检查透明效果。"""
    import glob
    files = sorted(files)
    n = int(np.ceil(np.sqrt(len(files))))
    a = np.zeros((cell * n, cell * n, 4), np.uint8)
    yy, xx = np.mgrid[0:cell * n, 0:cell * n]
    m = ((xx // 20 + yy // 20) % 2).astype(bool)
    a[..., 0] = np.where(m, 128, 40)
    a[..., 1] = np.where(m, 128, 40)
    a[..., 2] = np.where(m, 128, 200)
    a[..., 3] = 255
    sheet = Image.fromarray(a, "RGBA")
    for i, f in enumerate(files):
        ic = Image.open(f)
        r, c = i // n, i % n
        sheet.paste(ic, (c * cell + (cell - ic.width) // 2,
                         r * cell + (cell - ic.height) // 2), ic)
    sheet.convert("RGB").save(out_path)


# ---------------- 主流程 ----------------
def split(src_path, rows, cols, out_dir, prefix="icon",
          lenient_cells=None, canvas=0, check_sheet=True):
    lenient_cells = lenient_cells or set()
    os.makedirs(out_dir, exist_ok=True)

    img = Image.open(src_path).convert("RGBA")
    W, H = img.size
    print(f"原图 {W}x{H}, 切 {rows}x{cols} = {rows * cols} 格")
    icon = flood_background(img)

    cw, ch = W / cols, H / rows
    made = []
    for r in range(rows):
        for c in range(cols):
            cell = icon.crop((round(c * cw), round(r * ch),
                              round((c + 1) * cw), round((r + 1) * ch)))
            mode = "lenient" if (r + 1, c + 1) in lenient_cells else "strict"
            out_cell = process_cell(cell, mode)
            if out_cell is None:
                print(f"  r{r+1}c{c+1} 空白, 跳过")
                continue
            final = trim_and_canvas(out_cell, canvas)
            fp = os.path.join(out_dir, f"{prefix}_r{r+1:02d}c{c+1:02d}.png")
            final.save(fp)
            made.append(fp)
            tag = "宽松" if mode == "lenient" else "严格"
            print(f"  r{r+1}c{c+1} [{tag}] {final.width}x{final.height}")

    if check_sheet and made:
        sheet_path = os.path.join(out_dir, "_check_sheet.png")
        make_check_sheet(made, sheet_path)
        print(f"校验拼图: {sheet_path}")
    print(f"完成, 共 {len(made)} 个图标 -> {out_dir}")
    return made


def parse_cells(s):
    """'1,4;1,6;3,5' -> {(1,4),(1,6),(3,5)} (1-based 行列)"""
    cells = set()
    for part in (s or "").split(";"):
        part = part.strip()
        if not part:
            continue
        r, c = part.split(",")
        cells.add((int(r), int(c)))
    return cells


def main():
    parser = argparse.ArgumentParser(description="网格图标切割工具(透明背景)")
    parser.add_argument("image", nargs="?", help="原图路径")
    parser.add_argument("--rows", type=int, help="行数 (如 6 或 8)")
    parser.add_argument("--cols", type=int, help="列数 (如 6 或 8)")
    parser.add_argument("--out", help="输出目录")
    parser.add_argument("--prefix", default="icon", help="文件名前缀")
    parser.add_argument("--lenient-cells", default="",
                        help="宽松模式格子, 格式 '行,列;行,列' (1-based), 用于圆环即内容的图标")
    parser.add_argument("--canvas", type=int, default=0,
                        help="统一画布尺寸(0=按内容自适应)")
    parser.add_argument("--no-sheet", action="store_true", help="不生成校验拼图")
    args = parser.parse_args()

    src = args.image or input("原图路径: ").strip().strip('"')
    rows = args.rows or int(input("行数 (如 6 / 8): ").strip())
    cols = args.cols or int(input("列数 (如 6 / 8): ").strip())
    out = args.out or input("输出目录: ").strip().strip('"')

    split(src, rows, cols, out, prefix=args.prefix,
          lenient_cells=parse_cells(args.lenient_cells),
          canvas=args.canvas, check_sheet=not args.no_sheet)


if __name__ == "__main__":
    main()

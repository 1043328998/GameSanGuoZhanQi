# -*- coding: utf-8 -*-
"""把 assets/ui/_sliced/ 的临时切片按用途归位为正式命名，写入 data/ui_atlas.json。

- 移动到 assets/ui/chrome/（框体/条/槽）或 assets/ui/buttons/（按钮四态）
- 对可拉伸件自动估算 9-patch 边距（透明底：中带宽内首个全不透明列/行 = 边饰宽度）
- 渲染 assets/ui/_ninepatch_test.png 供人工核对拉伸效果
- OVERRIDES 可手工覆盖自动估算值；改 MAPPING 后重跑即可

用法: python tools/apply_ui_names.py
"""
import json
import os
import shutil

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SLICED = os.path.join(ROOT, "assets", "ui", "_sliced")
ATLAS = os.path.join(ROOT, "data", "ui_atlas.json")
TEST_SHEET = os.path.join(ROOT, "assets", "ui", "_ninepatch_test.png")

# temp名 -> (正式名, 目录, 用途, 是否估算9patch)
MAPPING = {
    "e01_panel_sq_blue":       ("portrait_frame",      "chrome",  "角色默认头像框", True),
    "e02_bar_iconslot":        ("party_item_bar",      "chrome",  "队伍信息栏角色项背景", True),
    "e03_panel_wide_plank":    ("backpack_panel",      "chrome",  "背包背景", True),
    "e04_frame_sq_small":      ("slot_studded",        "chrome",  "图标槽（铆钉角）", False),
    "e05_frame_sq_ornate":     ("character_panel",     "chrome",  "角色属性界面背景", True),
    "e06_frame_wide_ornate":   ("equipment_panel",     "chrome",  "装备面板", True),
    "e07_slot_sq_a":           ("slot_ornate_a",       "chrome",  "图标槽（繁饰角 a）", False),
    "e08_slot_sq_b":           ("slot_ornate_b",       "chrome",  "图标槽（繁饰角 b）", False),
    "e09_banner_cloud":        ("skill_menu_panel",    "chrome",  "技能界面背景", True),
    "e10_slot_sq_small":       ("slot_small",          "chrome",  "图标槽（小）", False),
    "e11_strip_slots6_a":      ("skill_bar_strip",     "chrome",  "技能栏（6 格槽条）", False),
    "e12_bar_dragon_a":        ("bar_hp",              "chrome",  "血条外框", True),
    "e13_bar_dragon_b":        ("bar_mp",              "chrome",  "蓝条外框", True),
    "e14_bar_dragon_c":        ("bar_exp",             "chrome",  "经验条外框", True),
    "e15_panel_vertical_tall": ("side_menu_panel",     "chrome",  "左侧菜单/任务日志面板", True),
    "e16_bar_input":           ("quest_item_bar",      "chrome",  "任务列表项背景", True),
    "e17_banner_cornercloud":  ("dialogue_banner",     "chrome",  "对话框背景/标题条", True),
    "e18_frame_rect":          ("sub_panel_frame",     "chrome",  "通用矩形子面板框（用途待确认）", True),
    "e19_btn_a_1":             ("btn_primary_normal",   "buttons", "主按钮-常态", True),
    "e20_btn_b_1":             ("btn_secondary_normal", "buttons", "次按钮-常态", True),
    "e21_panel_pillar_header": ("shop_panel",          "chrome",  "商店面板", True),
    "e22_panel_sq_blue_small": ("tooltip_panel",       "chrome",  "tooltip 信息板（道具/装备/技能/buff）", True),
    "e23_portrait_circle":     ("minimap_frame",       "chrome",  "小地图与地图标题边框", False),
    "e24_btn_a_2":             ("btn_primary_hover",    "buttons", "主按钮-悬停", True),
    "e25_btn_b_2":             ("btn_secondary_hover",  "buttons", "次按钮-悬停", True),
    "e26_btn_a_3":             ("btn_primary_pressed",  "buttons", "主按钮-按下", True),
    "e27_btn_b_3":             ("btn_secondary_pressed","buttons", "次按钮-按下", True),
    "e28_strip_slots6_b":      ("inventory_bar_strip", "chrome",  "商品栏/背包栏（6 格槽条）", False),
    "e29_btn_a_4":             ("btn_primary_disabled", "buttons", "主按钮-禁用", True),
    "e30_btn_b_4":             ("btn_secondary_disabled","buttons","次按钮-禁用", True),
}

# 手工覆盖 9-patch 边距 [l, t, r, b]（自动估算失真时填这里后重跑）
OVERRIDES = {
    # 左侧图标槽需保持固定：cap+槽约 270px，右端盖约 70px，上下边框约 14px
    "party_item_bar": [270, 14, 70, 14],
    # 龙首端饰件：端部宽按中带宽色差法实测（tools 内 est 对端饰不敏感）
    "bar_hp":  [160, 35, 158, 11],
    "bar_mp":  [86, 32, 135, 20],
    "bar_exp": [74, 9, 75, 7],
    # 半透明蓝底件：透明带法失效，用色差法实测（portrait 角云 ~100px；tooltip 顶带 148px）
    "portrait_frame": [98, 101, 98, 101],
    "tooltip_panel":  [28, 148, 29, 27],
    # 按钮端饰/端盖实测；pressed/disabled 为平面态，边距天然小
    "btn_primary_normal":    [67, 12, 69, 12],
    "btn_primary_hover":     [69, 12, 71, 12],
    "btn_primary_pressed":   [22, 12, 24, 12],
    "btn_primary_disabled":  [20, 12, 20, 12],
    "btn_secondary_normal":    [68, 12, 63, 12],
    "btn_secondary_hover":     [20, 12, 21, 12],
    "btn_secondary_pressed":   [25, 12, 27, 12],
    "btn_secondary_disabled":  [18, 12, 20, 12],
}

# 这类件端部装饰在垂直方向“超出”主体，用跨度稳定法而非透明带法
SPAN_ESTIMATE_PREFIXES = ("bar_",)


def est_nine_patch(img: Image.Image):
    """透明底包围盒件：中带宽内首个全不透明列/行即边饰宽度。"""
    a = (np.array(img)[..., 3] > 10)
    h, w = a.shape
    vband = a[int(h * 0.45):int(h * 0.55)]          # 水平中带宽 -> 左右边距
    hband = a[:, int(w * 0.45):int(w * 0.55)]       # 垂直中带宽 -> 上下边距
    vfull = vband.mean(axis=0) > 0.98
    hfull = hband.mean(axis=1) > 0.98

    def first_full(line, limit):
        for i in range(min(limit, len(line))):
            if line[i]:
                return i
        return 0

    ml = first_full(vfull, int(w * 0.45))
    mr = first_full(vfull[::-1], int(w * 0.45))
    mt = first_full(hfull, int(h * 0.45))
    mb = first_full(hfull[::-1], int(h * 0.45))
    return [ml, mt, mr, mb]


def est_span_margin(img: Image.Image):
    """端部装饰件（血条等）：左右用跨度法（端部列的垂直跨度 > 主体列），
    上下用透明带法（中列条带内首个全不透明行即边框厚度）。"""
    a = (np.array(img)[..., 3] > 10)
    h, w = a.shape

    def edges(spans):
        nz = np.where(spans > 0)[0]
        first, last = nz[0], nz[-1]
        seg = spans[first:last + 1]
        core = seg[len(seg) // 4: -len(seg) // 4 or None]
        body = np.percentile(core, 20) if len(core) else seg.min()
        limit = max(body * 1.25, 1)

        def edge(line):
            for i, s in enumerate(line):
                if 0 < s <= limit:
                    return i
            return 0
        return edge(seg), edge(seg[::-1])

    col_spans = np.zeros(w)
    for x in range(w):
        rows = np.where(a[:, x])[0]
        col_spans[x] = rows.max() - rows.min() + 1 if len(rows) else 0
    ml, mr = edges(col_spans)

    hband = a[:, int(w * 0.45):int(w * 0.55)]
    hfull = hband.mean(axis=1) > 0.98

    def first_full(line, limit):
        for i in range(min(limit, len(line))):
            if line[i]:
                return i
        return 0

    mt = first_full(hfull, int(h * 0.45))
    mb = first_full(hfull[::-1], int(h * 0.45))
    return [ml, mt, mr, mb]


def render_nine(img: Image.Image, m, tw, th):
    """PIL 端 9-slice 拉伸到 tw×th，用于核对。"""
    l, t, r, b = m
    w, h = img.size
    tw, th = max(tw, l + r + 4), max(th, t + b + 4)
    out = Image.new("RGBA", (tw, th))
    cw, ch = w - l - r, h - t - b
    tcw, tch = tw - l - r, th - t - b
    boxes = [  # (src box, dst box)
        ((0, 0, l, t), (0, 0, l, t)),
        ((l, 0, l + cw, t), (l, 0, l + tcw, t)),
        ((l + cw, 0, w, t), (l + tcw, 0, tw, t)),
        ((0, t, l, t + ch), (0, t, l, t + tch)),
        ((l, t, l + cw, t + ch), (l, t, l + tcw, t + tch)),
        ((l + cw, t, w, t + ch), (l + tcw, t, tw, t + tch)),
        ((0, t + ch, l, h), (0, t + tch, l, th)),
        ((l, t + ch, l + cw, h), (l, t + tch, l + tcw, th)),
        ((l + cw, t + ch, w, h), (l + tcw, t + tch, tw, th)),
    ]
    for sb, db in boxes:
        part = img.crop(sb)
        dw, dh = db[2] - db[0], db[3] - db[1]
        if part.size != (dw, dh):
            part = part.resize((dw, dh), Image.BILINEAR)
        out.paste(part, db[:2])
    return out


def main():
    old_atlas = json.load(open(ATLAS, encoding="utf-8"))["elements"]
    new_atlas, cells = {}, []
    for temp, (name, cat, usage, np_ok) in MAPPING.items():
        src = os.path.join(SLICED, f"{temp}.png")
        dst_dir = os.path.join(ROOT, "assets", "ui", cat)
        os.makedirs(dst_dir, exist_ok=True)
        dst = os.path.join(dst_dir, f"{name}.png")
        if os.path.exists(src):
            shutil.move(src, dst)
        elif not os.path.exists(dst):
            raise FileNotFoundError(f"找不到 {src} 或 {dst}")
        img = Image.open(dst)
        margins = None
        if np_ok:
            if name in OVERRIDES:
                margins = OVERRIDES[name]
            elif name.startswith(SPAN_ESTIMATE_PREFIXES):
                margins = est_span_margin(img)
            else:
                margins = est_nine_patch(img)
            tw = int(img.width * 1.6) if img.width > img.height else int(img.width * 1.25)
            th = int(img.height * 1.6) if img.height >= img.width else int(img.height * 1.25)
            cells.append((name, render_nine(img, margins, tw, th)))
        entry = old_atlas.get(temp) or next(
            (v for v in old_atlas.values() if v["file"].endswith(f"/{name}.png")), {})
        new_atlas[name] = {
            **entry,
            "file": f"assets/ui/{cat}/{name}.png",
            "usage": usage,
            "category": cat,
            "nine_patch": margins,
        }
        print(f"{temp:26s} -> {cat}/{name}.png  nine_patch={margins}")

    with open(ATLAS, "w", encoding="utf-8") as f:
        json.dump({"generated_by": "tools/slice_ui_sheet.py + apply_ui_names.py",
                   "elements": new_atlas}, f, ensure_ascii=False, indent=2)

    # 9-patch 拉伸核对表
    cols = 4
    cell_w = 420
    rows = (len(cells) + cols - 1) // cols
    cell_h = 300
    sheet = Image.new("RGB", (cols * cell_w, rows * (cell_h + 16)), (24, 24, 28))
    draw = ImageDraw.Draw(sheet)
    for i, (name, stretched) in enumerate(cells):
        s = stretched.copy()
        s.thumbnail((cell_w - 16, cell_h - 16), Image.LANCZOS)
        cx, cy = (i % cols) * cell_w, (i // cols) * (cell_h + 16)
        sheet.paste(s, (cx + (cell_w - s.width) // 2, cy + 8), s)
        draw.text((cx + 6, cy + cell_h - 2), name, fill=(220, 220, 220))
    sheet.save(TEST_SHEET)
    print(f"\natlas -> {os.path.relpath(ATLAS, ROOT)}  ({len(new_atlas)} 件)")
    print(f"test  -> {os.path.relpath(TEST_SHEET, ROOT)}  ({len(cells)} 件拉伸核对)")


if __name__ == "__main__":
    main()

# -*- coding: utf-8 -*-
"""从 data/characters.json + classes.json + ability-db 生成 单位清单.xlsx"""
import json
import os

from openpyxl import Workbook
from openpyxl.formatting.rule import DataBarRule
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load(p):
    with open(os.path.join(ROOT, p), encoding="utf-8") as f:
        return json.load(f)


characters = load("data/characters.json")["characters"]
classes = {c["id"]: c for c in load("data/classes.json")}
grades = {c["id"]: c for c in load("data/class_grades.json")["classes"]}
talents_db = {t["id"]: t for t in load("ability-db/talents.json")}
skills_db = {s["id"]: s for t in [None] for s in load("ability-db/skills.json")}
growth_db = {c["id"]: c for c in load("data/growth.json")["curves"]}

# ---------- 样式 ----------
ACCENT = "2F5B95"
HEADER_FILL = PatternFill("solid", fgColor=ACCENT)
BAND_FILL = PatternFill("solid", fgColor="EEF3FA")
TITLE_FONT = Font(name="微软雅黑", size=14, bold=True, color="1F3864")
HEADER_FONT = Font(name="微软雅黑", size=10, bold=True, color="FFFFFF")
CELL_FONT = Font(name="微软雅黑", size=10)
THIN = Side(style="thin", color="B0B8C4")
BORDER = Border(left=THIN, right=THIN, top=THIN, bottom=THIN)
CENTER = Alignment(horizontal="center", vertical="center", wrap_text=True)
LEFT = Alignment(horizontal="left", vertical="center", wrap_text=True)


def style_sheet(ws, headers, widths, n_rows, title, numeric_cols=()):
    ws.sheet_view.showGridLines = False
    ws.cell(row=1, column=1, value=title).font = TITLE_FONT
    ws.merge_cells(start_row=1, start_column=1, end_row=1, end_column=len(headers))
    ws.row_dimensions[1].height = 26
    for j, h in enumerate(headers, 1):
        c = ws.cell(row=2, column=j, value=h)
        c.font, c.fill, c.alignment, c.border = HEADER_FONT, HEADER_FILL, CENTER, BORDER
    ws.row_dimensions[2].height = 22
    for i in range(n_rows):
        r = 3 + i
        for j in range(1, len(headers) + 1):
            c = ws.cell(row=r, column=j)
            c.font = CELL_FONT
            c.border = BORDER
            c.alignment = CENTER if (j in numeric_cols or j <= 2) else LEFT
            if i % 2 == 1:
                c.fill = BAND_FILL
    for j, w in enumerate(widths, 1):
        ws.column_dimensions[get_column_letter(j)].width = w
    ws.freeze_panes = "A3"


def talent_desc(tid, rank):
    t = talents_db.get(tid)
    if not t:
        return tid, "（库中未找到）", ""
    name = t["name"] + (f" (rank{rank:g})" if rank and rank > 1 else "")
    desc = t["description"]
    for k, v in t.get("params", {}).items():
        desc = desc.replace("{%s}" % k, f"{v:g}")
    return name, t["category"], desc


def skill_line(sid):
    s = skills_db.get(sid)
    if not s:
        return None
    p = s["params"]
    return {
        "name": s["name"],
        "cat": s["category"],
        "mp": p.get("mp_cost", 0),
        "cd": p.get("cooldown", 0),
        "range": p.get("range", 0),
        "target": p.get("target", ""),
        "desc": s["description"],
    }


wb = Workbook()

# ---------- Sheet1 单位总览 ----------
ws = wb.active
ws.title = "单位总览"
headers = ["序号", "名称", "角色ID", "兵种", "队伍", "等级", "成长线",
           "HP", "MP", "攻击", "防御", "技巧", "移动", "射程", "射程模式",
           "评级(HP/MP/攻/防/技)", "天赋", "技能", "兵种效果 / 备注"]
widths = [5, 11, 20, 9, 7, 6, 16, 6, 6, 6, 6, 6, 6, 6, 12, 18, 14, 30, 34]

notes = {
    "chr_behemoth": "敌方 2×2 活动城墙（size 2，免疫森林加成，可踏上Ⅱ级地貌）",
    "chr_golem": "2×2 重型前排（classes.json 标注为玩家方，角色表为 enemy，待确认）；旋风斩扫周围",
    "chr_titan": "敌方 3×3 Boss（size 3，可踏上Ⅱ/Ⅲ级地貌，免疫森林加成）",
}

rows = []
for i, ch in enumerate(characters, 1):
    cid = ch["class"]
    cl = classes.get(cid, {})
    base = cl.get("base", {})
    gr = grades.get(cid, {})
    g = ch.get("growth", {})
    gline = g.get("active") or "无"
    rating = "/".join(gr.get(k, "-") for k in ("hp", "mp", "atk", "def", "tec"))
    tnames = "、".join(
        talent_desc(t, r)[0] for t, r in (ch.get("talents") or {}).items()
    ) or "—"
    snames = "、".join(skills_db[s]["name"] for s in ch.get("skills", []) if s in skills_db) or "—"
    note = notes.get(ch["id"], "")
    if cl.get("effects") and ch["id"] not in notes:
        note = "兵种效果：" + "、".join(
            f"{e.get('func')}({e.get('radius', e.get('fixed', e.get('distance', '')))})"
            for e in cl["effects"])
    rows.append([i, ch["name"], ch["id"], cl.get("name", cid), ch.get("team_default", ""),
                 int(ch.get("level", 1)), gline,
                 base.get("hp"), base.get("mp"), base.get("atk"), base.get("def"),
                 base.get("technique"), base.get("move"), base.get("range"),
                 cl.get("range_pattern", ""), rating, tnames, snames, note])

style_sheet(ws, headers, widths, len(rows), "当前单位清单 · 总览（数据源 data/characters.json + classes.json，2026-11-14）",
            numeric_cols=range(6, 15))
for i, row in enumerate(rows, 3):
    for j, v in enumerate(row, 1):
        ws.cell(row=i, column=j, value=v)
for col in ("H", "I", "J", "K", "L"):
    ws.conditional_formatting.add(f"{col}3:{col}{2 + len(rows)}",
                                  DataBarRule(start_type="num", start_value=0,
                                              end_type="num", end_value=45,
                                              color=ACCENT, showValue=True))

# ---------- Sheet2 技能明细 ----------
ws2 = wb.create_sheet("技能明细")
h2 = ["单位", "技能", "类别", "MP", "冷却", "射程", "目标", "效果说明"]
w2 = [12, 10, 8, 6, 6, 6, 16, 62]
data2 = []
for ch in characters:
    for sid in ch.get("skills", []):
        sl = skill_line(sid)
        if sl:
            data2.append([ch["name"], sl["name"], sl["cat"], sl["mp"], sl["cd"],
                          sl["range"], sl["target"], sl["desc"]])
        else:
            data2.append([ch["name"], sid, "?", "", "", "", "", "（技能库中未找到）"])
style_sheet(ws2, h2, w2, len(data2), "技能明细（MP=法力消耗，冷却单位：回合）", numeric_cols=(4, 5, 6))
for i, row in enumerate(data2, 3):
    for j, v in enumerate(row, 1):
        ws2.cell(row=i, column=j, value=v)

# ---------- Sheet3 天赋明细 ----------
ws3 = wb.create_sheet("天赋明细")
h3 = ["单位", "天赋", "类别", "Rank", "效果"]
w3 = [12, 12, 8, 7, 62]
data3 = []
for ch in characters:
    for tid, rank in (ch.get("talents") or {}).items():
        name, cat, desc = talent_desc(tid, rank)
        data3.append([ch["name"], name, cat, rank, desc])
style_sheet(ws3, h3, w3, len(data3), "天赋明细", numeric_cols=(4,))
for i, row in enumerate(data3, 3):
    for j, v in enumerate(row, 1):
        ws3.cell(row=i, column=j, value=v)

# ---------- Sheet4 成长线 ----------
ws4 = wb.create_sheet("成长线")
h4 = ["成长线", "档位等级", "解锁技能", "解锁天赋"]
w4 = [18, 10, 16, 30]
data4 = []
for gid, curve in growth_db.items():
    for tier in curve.get("tiers", []):
        sk = "、".join(skills_db[s]["name"] for s in tier.get("skills", []) if s in skills_db) or "—"
        tl = "、".join(
            f"{talents_db[t['id']]['name'] if t['id'] in talents_db else t['id']} rank{t.get('rank', 1):g}"
            for t in tier.get("talents", [])) or "—"
        data4.append([gid, tier["level"], sk, tl])
style_sheet(ws4, h4, w4, len(data4), "成长曲线（data/growth.json；角色经 growth.lines 引用，active 指定生效线）",
            numeric_cols=(2,))
for i, row in enumerate(data4, 3):
    for j, v in enumerate(row, 1):
        ws4.cell(row=i, column=j, value=v)

out = os.path.join(ROOT, "单位清单.xlsx")
wb.save(out)
print("saved:", out)
print("units:", len(rows), "skills:", len(data2), "talents:", len(data3), "growth tiers:", len(data4))

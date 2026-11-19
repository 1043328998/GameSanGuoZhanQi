# -*- coding: utf-8 -*-
"""数值重构三期数据落地（2026-11-20，设计裁定 4 项决策）：
1) 暴击/技巧（technique）整体移除：classes.json 全条目删 base/growth.technique，class_grades.json 删 tec 评级
2) 大体型保留并按新数值量级重定值（暂定，待实机手感回调）：巨兽 12/5/2/3，魔像 12/4/3/3，泰坦 18/6/2/2
3) 旧兵种移除：classes -9（轻步兵/武术家/长弓兵/弓骑兵/投石车/谋士/咒师/医师/掠骑），class_grades 同步 -9；
   characters -17（9 旧兵种档案 + 谋士五系拆分 5 + 策士旧四系 4——四系技能全是已删旧技，关卡只用 chr_tactician_fire）
   skills 58→13、talents 30→8（按保留名单过滤）；魔像旋风斩（已删技能）随之摘除，变纯近战；
   GM 测试角色 99999999 改指剑卫；chr_bow_soldier 成长线清空（设计表弓手无成长线）；
   唯一成长线 line_bow_soldier（全旧内容）整条删除，换 line_xiandeng 机制示例线；
   致盲 buff 唯一施加技"盲目"在被删名单 → buff 一并删除
4) 玩家专属 5 精锐（大内侍卫/白羽谋臣/神机大营/羽林重骑/先登虎贲）team_default 均 player，
   Map1001 未写 deploy.roster → roster 自动取全档案，已在角色池中，本脚本无需改动（回归验证）
配套代码（unit/combat_resolver/forecast_panel/save_system 等）已先行落地，见项目进度 11-20 三期行。
"""
import json, io, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def load(p):
    with io.open(os.path.join(ROOT, p), encoding="utf-8") as f:
        return json.load(f)

def save(p, d):
    with io.open(os.path.join(ROOT, p), "w", encoding="utf-8", newline="\n") as f:
        json.dump(d, f, ensure_ascii=False, indent=1)
        f.write("\n")

DEL_CLASSES = ["light_infantry", "pugilist", "long_bowman", "bow_rider", "catapult",
               "counselor", "curser", "physician", "raider_cavalry"]
KEEP_SKILLS = {"xian_deng", "displacement", "arrow_rain", "breakthrough_dash", "sinister_scheme",
               "horse_cleave", "emergency_supply", "pierce", "fire_plan", "supply_pack",
               "huge_wave", "charged_shot", "lie_zhen"}
KEEP_TALENTS = {"guard", "cavalry_hunter", "arcane_insight", "steady_shot", "raid_charge",
                "spear_forest", "raid_rush", "jie_sha"}
DEL_CHARS = ["chr_light_infantry", "chr_pugilist", "chr_long_bowman", "chr_bow_rider", "chr_catapult",
             "chr_counselor_fire", "chr_counselor_thunder", "chr_counselor_wind",
             "chr_counselor_earth", "chr_counselor_water",
             "chr_curser", "chr_physician", "chr_raider_cavalry",
             "chr_tactician_thunder", "chr_tactician_wind", "chr_tactician_earth", "chr_tactician_water"]

# ---------- classes.json：删 9 兵种 + 全条目去 technique + 大体型重定值 ----------
classes = load("data/classes.json")
classes = [c for c in classes if c["id"] not in DEL_CLASSES]
by_id = {c["id"]: c for c in classes}
for c in classes:
    c.get("base", {}).pop("technique", None)
    c.get("growth", {}).pop("technique", None)

# 大体型新数值（2026-11-20 暂定：与 v6 兵种表同量级 HP8~12，Boss 泰坦上限 18）
behemoth = by_id["behemoth"]
behemoth["base"].update({"hp": 12, "atk": 5, "def": 2})
behemoth["growth"].update({"hp": 2, "atk": 0.5, "def": 0.2})
golem = by_id["golem"]
golem["base"].update({"hp": 12, "atk": 4, "def": 3})
golem["growth"].update({"hp": 2, "atk": 0.4, "def": 0.3})
golem["role"] = "玩家 2×2 重型前排：慢速高防铁坨，纯近战（旋风斩随旧技能体系移除，2026-11-20）"
titan = by_id["titan"]
titan["base"].update({"hp": 18, "atk": 6, "def": 2})
titan["growth"].update({"hp": 2.5, "atk": 0.6, "def": 0.2})
save("data/classes.json", classes)

# ---------- class_grades.json：删 9 条 + 去 tec ----------
grades_doc = load("data/class_grades.json")
grades_doc["classes"] = [g for g in grades_doc["classes"] if g["id"] not in DEL_CLASSES]
for g in grades_doc["classes"]:
    g.pop("tec", None)
save("data/class_grades.json", grades_doc)

# ---------- characters.json：删 17 档案 + GM 改剑卫 + 弓兵线清空 + 魔像摘旋风斩 ----------
chars_doc = load("data/characters.json")
chars = [c for c in chars_doc["characters"] if c["id"] not in DEL_CHARS]
by_char = {c["id"]: c for c in chars}
by_char["99999999"]["class"] = "sword_warden"
by_char["99999999"]["notes"] = "GM 测试角色（2026-11-20 起挂剑卫；旧挂轻步兵已移除）"
by_char["chr_bow_soldier"]["growth"] = {"active": "", "lines": []}
by_char["chr_bow_soldier"]["notes"] = "框架兵种（设计.xlsx v6）：弓手，镂空菱形2格，蓄力一击（设计表无成长线）"
by_char["chr_golem"]["skills"] = [s for s in by_char["chr_golem"]["skills"] if s != "whirlwind"]
chars_doc["characters"] = chars
save("data/characters.json", chars_doc)

# ---------- skills.json：58 → 13 ----------
skills = load("ability-db/skills.json")
skills = [s for s in skills if s["id"] in KEEP_SKILLS]
save("ability-db/skills.json", skills)

# ---------- talents.json：30 → 8 ----------
talents = load("ability-db/talents.json")
talents = [t for t in talents if t["id"] in KEEP_TALENTS]
# 反骑兵名单卫生：剔除已删兵种（掠骑/弓骑兵）
for t in talents:
    if t["id"] == "cavalry_hunter":
        t["gameplay"]["cavalry_ids"] = [c for c in t["gameplay"].get("cavalry_ids", [])
                                        if c not in DEL_CLASSES]
save("ability-db/talents.json", talents)

# ---------- buffs.json：删致盲（唯一施加技"盲目"随旧技能移除） ----------
buffs = load("ability-db/buffs.json")
buffs = [b for b in buffs if b["id"] != "blind"]
save("ability-db/buffs.json", buffs)

# ---------- growth.json：line_bow_soldier（全旧内容）→ line_xiandeng 机制示例线 ----------
growth_doc = load("data/growth.json")
growth_doc["curves"] = [{
    "id": "line_xiandeng",
    "tiers": [
        {"level": 3, "skills": ["lie_zhen"], "talents": []},
        {"level": 6, "skills": [], "talents": [{"id": "jie_sha", "rank": 1}]},
        {"level": 10, "skills": [], "talents": [{"id": "jie_sha", "rank": 2}]},
    ],
}]
save("data/growth.json", growth_doc)

print("OK: classes=%d grades=%d characters=%d skills=%d talents=%d buffs=%d curves=%d" %
      (len(classes), len(grades_doc["classes"]), len(chars), len(skills), len(talents), len(buffs),
       len(growth_doc["curves"])))

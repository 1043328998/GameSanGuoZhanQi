# -*- coding: utf-8 -*-
"""2026-11-19 晚间批次：数值全部回到设计案原值（撤销 ×4 换算）。

改动范围：
1. data/classes.json — 11 个兵种 base.hp/mp/atk/def ÷4（move/range/technique 不动）。
2. data/characters.json — 移除 mp_regen_2/3/4/5；策士系与白羽谋臣挂 mp_regen_1（凑 2/回合）。
3. ability-db/skills.json — 技能 mp_cost/power 回设计值；描述恢复 【/攻击±N/】 动态记号
   （AbilityDesc 按查看者攻击实化、RichText 数字标红）；新增 mp_regen_1 定义。
4. ability-db/buffs.json — 碎甲/虚弱 -4 → -1。
5. ability-db/talents.json — 反骑兵 cavalry_bonus 8 → 2；侧袭 bonus 4 → 1。
"""
import json, io, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def load(p):
    with io.open(os.path.join(ROOT, p), encoding="utf-8") as f:
        return json.load(f)

def save(p, d):
    with io.open(os.path.join(ROOT, p), "w", encoding="utf-8") as f:
        json.dump(d, f, ensure_ascii=False, indent=1)
        f.write("\n")

# ---------- 1. classes ÷4 ----------
CLASS_SCALE = ["sword_warden", "heavy_guard", "lancer", "tactician", "bow_soldier",
               "light_cavalry", "heavy_cavalry", "imperial_guard", "white_strategist",
               "shenji_camp", "yulin_heavy_cavalry"]
classes_db = load("data/classes.json")
classes = classes_db["classes"] if isinstance(classes_db, dict) else classes_db
n = 0
for c in classes:
    if c.get("id") in CLASS_SCALE:
        b = c["base"]
        for k in ("hp", "mp", "atk", "def"):
            b[k] = int(b[k]) // 4
        n += 1
save("data/classes.json", classes_db)
print("classes scaled:", n)

# ---------- 2. characters 回蓝被动 ----------
REMOVE_REGEN = {"mp_regen_2", "mp_regen_3", "mp_regen_4", "mp_regen_5"}
NEED_REGEN_1 = {"chr_tactician_fire", "chr_white_strategist"}  # 设计 2/回合
chars_db = load("data/characters.json")
n = 0
for c in chars_db["characters"]:
    sk = c.get("skills")
    if not isinstance(sk, list):
        continue
    new = [s for s in sk if s not in REMOVE_REGEN]
    if c.get("id") in NEED_REGEN_1 and "mp_regen_1" not in new:
        new.append("mp_regen_1")
    if new != sk:
        c["skills"] = new
        n += 1
save("data/characters.json", chars_db)
print("characters touched:", n)

# ---------- 3. skills 回设计值 + 动态记号描述 ----------
SKILL_FIX = {
    "fire_plan": {
        "params": {"mp_cost": 4.0},
        "gameplay": {"effects": [{"atk_scale": 1.0, "func": "damage", "power": 3.0}]},
        "description": "对目标造成【/攻击+3/】点伤害（策士系无视防御；单体技能触发反击）",
    },
    "supply_pack": {
        "params": {"mp_cost": 4.0},
        "gameplay": {"effects": [{"atk_scale": 1.0, "func": "heal", "power": 2.0}]},
        "description": "恢复友方【/攻击+2/】点生命",
    },
    "huge_wave": {
        "params": {"mp_cost": 4.0},
        "gameplay": {"effects": [{"area": "line_wide", "area_size": 3.0, "atk_scale": 1.0,
                                  "friendly_fire": True, "func": "aoe_damage", "power": -1.0},
                                 {"distance": 1.0, "func": "knockback"}]},
        "description": "对面向3×3范围所有单位造成【/攻击-1/】点伤害并击退1格（不分敌我）",
    },
    "arrow_rain": {
        "params": {"mp_cost": 4.0},
        "gameplay": {"effects": [{"area": "diamond", "area_size": 1.0, "atk_scale": 1.0,
                                  "friendly_fire": True, "func": "aoe_damage", "power": -2.0},
                                 {"buff": "sunder_armor", "func": "apply_buff", "to": "aoe_victims"}]},
        "description": "选择射程内空格，对菱形1格内所有单位造成【/攻击-2/】点伤害并施加【碎甲】1回合（不分敌我）",
    },
    "charged_shot": {
        "params": {"mp_cost": 2.0},
        "gameplay": {"effects": [{"atk_scale": 0.0, "func": "damage", "power": 6.0}]},
        "description": "对射程内敌方造成【6-防御】点伤害（镂空射程；单体技能触发反击）",
    },
    "displacement": {
        "params": {"mp_cost": 4.0},
        "gameplay": {"effects": [{"func": "swap", "power": 2.0}]},
        "description": "与菱形2格内任一单位（不分敌我）交换位置，自身恢复【2】点HP",
    },
    "sinister_scheme": {
        "params": {"mp_cost": 4.0},
        "description": "目标获得【虚弱】1回合（攻击-1）",
    },
    "breakthrough_dash": {
        "params": {"mp_cost": 4.0},
        "gameplay": {"effects": [{"atk_scale": 1.0, "func": "dash_strike", "power": -1.0, "reach": 5.0}]},
        "description": "沿面向突刺5格：穿越的所有单位受到【/攻击-1/】点伤害（不分敌我），停在最后空格",
    },
}
skills_db = load("ability-db/skills.json")
skills = skills_db["skills"] if isinstance(skills_db, dict) else skills_db
n = 0
for s in skills:
    fix = SKILL_FIX.get(s.get("id"))
    if not fix:
        continue
    s["params"].update(fix.get("params", {}))
    if "gameplay" in fix:
        s["gameplay"] = fix["gameplay"]
    if "description" in fix:
        s["description"] = fix["description"]
    s["updatedAt"] = "2026-11-19T23:30:00"
    n += 1
# 新增 mp_regen_1（+1/回合）
if not any(s.get("id") == "mp_regen_1" for s in skills):
    skills.append({
        "category": "辅助", "createdAt": "2026-11-19T23:30:00",
        "description": "每回合 MP 回复 +1（被动）",
        "gameplay": {"effects": [{"kind": "mp_regen", "value": 1.0}], "type": "passive"},
        "icon": "🔷", "id": "mp_regen_1", "name": "法力恢复+1",
        "params": {}, "rarity": "", "status": "enabled", "tags": ["被动"],
        "updatedAt": "2026-11-19T23:30:00",
    })
save("ability-db/skills.json", skills_db)
print("skills fixed:", n)

# ---------- 4. buffs ----------
buffs_db = load("ability-db/buffs.json")
buffs = buffs_db["buffs"] if isinstance(buffs_db, dict) else buffs_db
for b in buffs:
    if b.get("id") == "sunder_armor":
        b["gameplay"]["modifiers"][0]["value"] = -1.0
        b["description"] = "防御-1（Def 允许为负，受到伤害增加）"
        b["updatedAt"] = "2026-11-19T23:30:00"
    elif b.get("id") == "wither":
        b["gameplay"]["modifiers"][0]["value"] = -1.0
        b["description"] = "1 回合内攻击 -1（重复施加刷新持续时间）"
        b["updatedAt"] = "2026-11-19T23:30:00"
save("ability-db/buffs.json", buffs_db)
print("buffs fixed: 2")

# ---------- 5. talents ----------
talents_db = load("ability-db/talents.json")
talents = talents_db["talents"] if isinstance(talents_db, dict) else talents_db
for t in talents:
    if t.get("id") == "cavalry_hunter":
        t["params"]["cavalry_bonus"] = 2.0
        t["description"] = "攻击骑兵时，攻击+2"
        t["updatedAt"] = "2026-11-19T23:30:00"
    elif t.get("id") == "light_charge":
        t["params"]["bonus"] = 1.0
        t["description"] = "主动攻击前本回合移动≥4格则攻击+1"
        t["updatedAt"] = "2026-11-19T23:30:00"
save("ability-db/talents.json", talents_db)
print("talents fixed: 2")
print("DONE")

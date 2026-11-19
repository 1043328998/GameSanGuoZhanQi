# -*- coding: utf-8 -*-
"""数值重构二期数据落地（2026-11-20）：
buffs +2（脱力/列阵）｜skills +2（先登/列阵）改 1（斩马→自身 AOE）｜talents +5（枪林/千里奔袭/截杀/蓄势/奔袭）
｜classes 改 6 补 3（mp_regen/追击/护卫半径/击退 + 先登虎贲/北地虎卫/西羌轻骑）｜characters 改 4 补 3。
配套代码（skill_executor/ability_resolver/unit/ability_config）已先行落地，见项目进度 11-20 行。
"""
import json, io, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NOW = "2026-11-20T01:20:00"

def load(p):
    with io.open(os.path.join(ROOT, p), encoding="utf-8") as f:
        return json.load(f)

def save(p, d):
    with io.open(os.path.join(ROOT, p), "w", encoding="utf-8", newline="\n") as f:
        json.dump(d, f, ensure_ascii=False, indent=1)
        f.write("\n")

# ---------- buffs.json：脱力 / 列阵 ----------
buffs = load("ability-db/buffs.json")
def upsert_buff(bid, entry):
    for i, b in enumerate(buffs):
        if b.get("id") == bid:
            buffs[i] = entry
            return "改"
    buffs.append(entry)
    return "增"

upsert_buff("exhaustion", {
    "category": "减益", "createdAt": NOW, "updatedAt": NOW,
    "description": "攻击-2（造成伤害后移除）",
    "gameplay": {"modifiers": [{"op": "add", "stat": "atk", "value": -2.0}], "remove_on": "deal_damage"},
    "icon": "🥀", "id": "exhaustion", "name": "脱力",
    "params": {"debuff": True, "duration": 1.0, "stack": "refresh"},
    "rarity": "", "status": "enabled", "tags": [],
})
upsert_buff("formation", {
    "category": "增益", "createdAt": NOW, "updatedAt": NOW,
    "description": "防御+1，无法被击退",
    "gameplay": {"knockback_immune": True, "modifiers": [{"op": "add", "stat": "def", "value": 1.0}]},
    "icon": "🛡️", "id": "formation", "name": "列阵",
    "params": {"duration": 1.0, "stack": "refresh"},
    "rarity": "", "status": "enabled", "tags": [],
})
save("ability-db/buffs.json", buffs)

# ---------- skills.json：先登 / 列阵 / 斩马改 ----------
skills = load("ability-db/skills.json")
def upsert_skill(sid, entry):
    for i, s in enumerate(skills):
        if s.get("id") == sid:
            skills[i] = entry
            return "改"
    skills.append(entry)
    return "增"

upsert_skill("xian_deng", {
    "category": "攻击", "createdAt": NOW, "updatedAt": NOW,
    "description": "对目标造成【防御+2】点伤害并击退1格，若目标被阻挡则施加【脱力】1回合",
    "gameplay": {"effects": [
        {"blocked_buff": "exhaustion", "func": "def_plus_strike", "knock_distance": 1.0, "plus": 2.0}
    ], "type": "active"},
    "icon": "🪓", "id": "xian_deng", "name": "先登",
    "params": {"cooldown": 0.0, "mp_cost": 4.0, "range": 1.0, "target": "unit_enemy"},
    "rarity": "普通", "status": "enabled", "tags": [],
})
upsert_skill("lie_zhen", {
    "category": "辅助", "createdAt": NOW, "updatedAt": NOW,
    "description": "自身获得【列阵】1回合（防御+1，无法被击退）",
    "gameplay": {"effects": [{"buff": "formation", "func": "apply_buff", "to": "self"}], "type": "active"},
    "icon": "🎖️", "id": "lie_zhen", "name": "列阵",
    "params": {"cooldown": 0.0, "mp_cost": 3.0, "range": 1.0, "target": "self"},
    "rarity": "普通", "status": "enabled", "tags": [],
})
upsert_skill("horse_cleave", {
    "category": "攻击", "createdAt": "2026-11-20T00:10:00", "updatedAt": NOW,
    "description": "对自身菱形1格内所有单位造成【攻击-1】点伤害并施加【断足】1回合（不分敌我，不含自身）",
    "gameplay": {"effects": [
        {"area": "diamond", "area_size": 1.0, "atk_scale": 1.0, "damage_type": "physical",
         "except_self": True, "friendly_fire": True, "func": "aoe_damage", "power": -1.0},
        {"buff": "maim", "func": "apply_buff", "to": "aoe_victims"}
    ], "type": "active"},
    "icon": "🗡️", "id": "horse_cleave", "name": "斩马",
    "params": {"cooldown": 0.0, "mp_cost": 4.0, "range": 1.0, "target": "self"},
    "rarity": "普通", "status": "enabled", "tags": [],
})
save("ability-db/skills.json", skills)

# ---------- talents.json：枪林 / 千里奔袭 / 截杀 / 蓄势 / 奔袭 ----------
talents = load("ability-db/talents.json")
def upsert_talent(tid, entry):
    for i, t in enumerate(talents):
        if t.get("id") == tid:
            talents[i] = entry
            return "改"
    talents.append(entry)
    return "增"

upsert_talent("spear_forest", {
    "category": "攻击", "createdAt": NOW, "updatedAt": NOW,
    "description": "反击时，攻击+{bonus}",
    "gameplay": {"type": "counter_up"}, "icon": "🔱", "id": "spear_forest", "name": "枪林",
    "params": {"bonus": 2.0}, "rarity": "普通", "status": "enabled", "tags": [],
})
upsert_talent("raid_rush", {
    "category": "攻击", "createdAt": NOW, "updatedAt": NOW,
    "description": "主动攻击前移动≥{threshold}格，攻击后恢复{heal}点HP",
    "gameplay": {"type": "charge_heal"}, "icon": "🏇", "id": "raid_rush", "name": "千里奔袭",
    "params": {"heal": 3.0, "threshold": 5.0}, "rarity": "稀有", "status": "enabled", "tags": [],
})
upsert_talent("jie_sha", {
    "category": "攻击", "createdAt": NOW, "updatedAt": NOW,
    "description": "主动攻击造成击杀后，原地再行动（每{cooldown}回合1次）",
    "gameplay": {"type": "kill_re_action"}, "icon": "⚔️", "id": "jie_sha", "name": "截杀",
    "params": {"cooldown": 1.0}, "rarity": "稀有", "status": "enabled", "tags": [],
})
upsert_talent("steady_shot", {
    "category": "攻击", "createdAt": NOW, "updatedAt": NOW,
    "description": "攻击前未移动，攻击+{bonus}",
    "gameplay": {"type": "no_move_atk"}, "icon": "🎯", "id": "steady_shot", "name": "蓄势",
    "params": {"bonus": 1.0}, "rarity": "普通", "status": "enabled", "tags": [],
})
upsert_talent("raid_charge", {
    "category": "攻击", "createdAt": NOW, "updatedAt": NOW,
    "description": "攻击前移动≥{threshold}格，攻击+{bonus}",
    "gameplay": {"type": "charge"}, "icon": "💨", "id": "raid_charge", "name": "奔袭",
    "params": {"bonus": 1.0, "threshold": 4.0}, "rarity": "普通", "status": "enabled", "tags": [],
})
save("ability-db/talents.json", talents)

# ---------- classes.json ----------
classes = load("data/classes.json")
def cls(cid):
    return next(c for c in classes if c["id"] == cid)

cls("sword_warden")["base"]["mp_regen"] = 2
cls("sword_warden")["effects"] = [{"fixed": 1.0, "func": "followup_lowest", "radius": 1.0}]
cls("imperial_guard")["effects"] = [{"fixed": 1.0, "func": "followup_lowest", "radius": 1.0}]
cls("white_strategist")["base"]["mp_regen"] = 2
cls("tactician")["base"]["mp_regen"] = 2
cls("heavy_guard")["effects"] = [{"func": "guard", "radius": 1.0}]  # 设计：菱形1内承伤（原旧体系半径2）
cls("yulin_heavy_cavalry")["effects"] = [{"distance": 1.0, "func": "knockback", "threshold": 4.0}]

def upsert_class(cid, entry):
    for i, c in enumerate(classes):
        if c["id"] == cid:
            classes[i] = entry
            return "改"
    classes.append(entry)
    return "增"

upsert_class("xiandeng_huben", {
    "id": "xiandeng_huben", "name": "先登虎贲",
    "base": {"hp": 10, "mp": 4, "atk": 4, "def": 2, "move": 3, "range": 1, "technique": 10, "mp_regen": 1},
    "growth": {}, "range_pattern": "diamond", "sprite_art": "static",
    "effects": [{"func": "guard", "radius": 2.0}],  # 菱形2内友方受攻击/技能时承伤（每回合1次）
})
upsert_class("beidi_huwei", {
    "id": "beidi_huwei", "name": "北地虎卫",
    "base": {"hp": 12, "mp": 4, "atk": 4, "def": 1, "move": 2, "range": 2, "technique": 10, "mp_regen": 1},
    "growth": {}, "range_pattern": "cross", "sprite_art": "static",
    "effects": [],
})
upsert_class("xiqiang_light_cavalry", {
    "id": "xiqiang_light_cavalry", "name": "西羌轻骑",
    "base": {"hp": 8, "mp": 0, "atk": 5, "def": 0, "move": 5, "range": 1, "technique": 10},
    "growth": {}, "range_pattern": "diamond", "sprite_art": "static",
    "effects": [],
})
save("data/classes.json", classes)

# ---------- characters.json ----------
chars_doc = load("data/characters.json")
chars = chars_doc["characters"]
def ch(cid):
    return next(c for c in chars if c["id"] == cid)

ch("chr_shenji_camp")["talents"] = {"steady_shot": 1.0}
ch("chr_bow_soldier")["talents"] = {"steady_shot": 1.0}
ch("chr_light_cavalry")["talents"] = {"raid_charge": 1.0}
ch("chr_imperial_guard")["skills"] = ["horse_cleave", "displacement"]  # 设计：斩马+移形换位

def upsert_char(cid, entry):
    for i, c in enumerate(chars):
        if c["id"] == cid:
            chars[i] = entry
            return "改"
    chars.append(entry)
    return "增"

upsert_char("chr_xiandeng_huben", {
    "class": "xiandeng_huben", "growth": {"active": "", "lines": []}, "id": "chr_xiandeng_huben",
    "level": 1.0, "name": "先登虎贲",
    "notes": "框架兵种（设计.xlsx v6）：玩家专属，菱形2内承伤，携带先登+紧急补给",
    "portrait": "", "skills": ["xian_deng", "emergency_supply"], "sprite": "",
    "talents": {}, "team_default": "player",
})
upsert_char("chr_beidi_huwei", {
    "class": "beidi_huwei", "growth": {"active": "", "lines": []}, "id": "chr_beidi_huwei",
    "level": 1.0, "name": "北地虎卫",
    "notes": "框架兵种（设计.xlsx v6）：反骑+枪林，携带对穿+列阵",
    "portrait": "", "skills": ["pierce", "lie_zhen"], "sprite": "",
    "talents": {"cavalry_hunter": 1.0, "spear_forest": 1.0}, "team_default": "enemy",
})
upsert_char("chr_xiqiang_light_cavalry", {
    "class": "xiqiang_light_cavalry", "growth": {"active": "", "lines": []}, "id": "chr_xiqiang_light_cavalry",
    "level": 1.0, "name": "西羌轻骑",
    "notes": "框架兵种（设计.xlsx v6）：奔袭+千里奔袭+截杀",
    "portrait": "", "skills": [], "sprite": "",
    "talents": {"raid_charge": 1.0, "raid_rush": 1.0, "jie_sha": 1.0}, "team_default": "enemy",
})
save("data/characters.json", chars_doc)

print("OK: buffs=%d skills=%d talents=%d classes=%d characters=%d" %
      (len(buffs), len(skills), len(talents), len(classes), len(chars)))

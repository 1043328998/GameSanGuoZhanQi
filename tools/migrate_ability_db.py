#!/usr/bin/env python3
"""migrate_ability_db.py — 阶段②一次性迁移：data/ 正式内容 → ability-db/ 单源仓库。

数据源（只读）：data/talents.json（可解锁天赋）、data/abilities.json（兵种能力，统一为普通天赋）、
            data/skills.json、data/buffs.json
产物（覆盖写）：ability-db/talents.json / skills.json / buffs.json（示例数据随之清除）
               tools/ability_migration_bindings.json（阶段③用：兵种 → 天赋引用 + rank）

规范：docs/能力配置规范.md。标量 → params，结构 → gameplay，desc → description。
幂等：重复运行结果一致（来源不变则输出不变，仅时间戳更新）。
"""
import json
import os
import datetime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.path.join(ROOT, "data")
DB = os.path.join(ROOT, "ability-db")
BINDINGS_OUT = os.path.join(ROOT, "tools", "ability_migration_bindings.json")

NOW = datetime.datetime.now().isoformat(timespec="seconds")

TALENT_ICONS = {  # assets/icons/talents/ 已有的正式图标
    "deadshot": "res://assets/icons/talents/deadshot.png",
    "savage_charge": "res://assets/icons/talents/savage_charge.png",
    "bloodlust": "res://assets/icons/talents/bloodlust.png",
}


def load(name):
    with open(os.path.join(DATA, name), "r", encoding="utf-8") as f:
        return json.load(f)


def entry(iid, name, description, category, icon, params, gameplay, tags, rarity="普通"):
    return {
        "id": iid, "name": name, "description": description,
        "category": category, "rarity": rarity, "status": "enabled",
        "icon": icon, "tags": tags,
        "params": params, "gameplay": gameplay,
        "createdAt": NOW, "updatedAt": NOW,
    }


CONTENT_KEYS = {"name", "icon", "desc", "description", "type"}


def rank1_scalars(top, ranks):
    """rank 1 生效标量 = 顶层标量（剔除内容/结构键）被 ranks[0] 同名覆盖；
    触发类（ranks[0].effects）取首条效果的标量参数（剔除 func）。"""
    out = {k: v for k, v in top.items()
           if k not in CONTENT_KEYS and isinstance(v, (int, float, str, bool))}
    if ranks:
        r0 = ranks[0]
        for k, v in r0.items():
            if k != "effects" and isinstance(v, (int, float, str, bool)):
                out[k] = v
        effs = r0.get("effects")
        if isinstance(effs, list) and effs and isinstance(effs[0], dict):
            for k, v in effs[0].items():
                if k != "func" and isinstance(v, (int, float, str, bool)):
                    out[k] = v
    return out


GAMEPLAY_EXCLUDE = {"name", "icon", "desc", "description"}  # gameplay 只剔内容键，保留 type


def gameplay_fields(orig):
    """gameplay = 原始条目的结构内容：type/effects/ranks + 非标量字段（如 cavalry_ids），
    剔除 name/icon/desc 内容键与标量（标量已进 params）。"""
    return {k: v for k, v in orig.items()
            if k not in GAMEPLAY_EXCLUDE
            and (k in ("type", "effects", "ranks") or isinstance(v, (list, dict)))}


def migrate_unlockable_talents(talents_obj):
    out = []
    for tid, t in talents_obj.items():
        if str(tid).startswith("_"):
            continue
        out.append(entry(
            iid=tid, name=t["name"], description=t.get("desc", ""),
            category="攻击", icon=TALENT_ICONS.get(tid, "🏅"),
            params=rank1_scalars(t, t.get("ranks", [])),
            gameplay=gameplay_fields(t),
            tags=["可解锁"],
        ))
    return out


def migrate_class_abilities(abils_obj):
    """兵种能力 → 普通天赋（无「专属」概念）；弓兵两档并入 deadshot 档位引用。"""
    out = []
    bindings = {}
    # 语义化新天赋（abilities.json 条件/行动类，按 type 迁移，id/name 为迁移时拟定）
    CONDITIONAL = {
        "pugilist":     ("second_act",   "再行动",   "辅助", "🌀", "re_action"),
        "lancer":       ("cavalry_hunter", "反骑兵", "攻击", "🐎", "anti_cavalry"),
        "bow_rider":    ("hit_and_run",  "游击",     "辅助", "🏹", "bonus_move"),
        "light_cavalry": ("light_charge", "轻骑冲锋", "攻击", "⚡", "charge"),
        "raider_cavalry": ("momentum",    "袭掠冲锋", "攻击", "🌪️", "charge_per_step"),
        "heavy_cavalry": ("heavy_charge", "重装冲锋", "攻击", "🐗", "charge"),
    }
    # 显示类（无 type）统一为普通天赋，供 classes.json 引用做面板展示
    DISPLAY = {
        "light_infantry": ("guard", "护卫", "周围友军被普通攻击命中时代为承受伤害（伤害数值不变）", "防御", "🛡️"),
        "heavy_guard":    ("guard", "护卫", "周围友军被普通攻击命中时代为承受伤害（伤害数值不变）", "防御", "🛡️"),
        "sword_warden":   ("followup", "追击", "普通攻击命中后追加固定伤害", "攻击", "⚔️"),
        "catapult":       ("splash", "溅射", "命中后对目标周围的单位追加固定伤害（含敌我）", "攻击", "💥"),
    }
    # 与可解锁天赋同源的兵种能力：不建新条目，阶段③ 由 classes.json 引用 deadshot + rank
    ALIAS = {"bow_soldier": ("deadshot", 1), "long_bowman": ("deadshot", 2)}

    seen = set()
    for cid, a in abils_obj.items():
        if str(cid).startswith("_"):
            continue
        if cid in ALIAS:
            tid, rank = ALIAS[cid]
            bindings.setdefault(cid, []).append({"talent": tid, "rank": rank})
            continue
        if "type" in a:
            tid, name, cat, emoji, _t = CONDITIONAL[cid]
            out.append(entry(
                iid=tid, name=name, description=a.get("desc", ""),
                category=cat, icon=emoji,
                params=rank1_scalars(a, a.get("ranks", [])),
                gameplay=gameplay_fields(a),
                tags=[],
            ))
        else:
            tid, name, desc, cat, emoji = DISPLAY[cid]
            if tid in seen:
                bindings.setdefault(cid, []).append({"talent": tid})
                continue
            seen.add(tid)
            out.append(entry(
                iid=tid, name=name, description=desc,
                category=cat, icon=emoji,
                params={}, gameplay={}, tags=[],
            ))
        bindings.setdefault(cid, []).append({"talent": tid})
    return out, bindings


def migrate_skills(skills_arr):
    out = []
    CAT = {"fireball": "攻击", "thunder_strike": "攻击", "shadow_burst": "攻击",
           "curse": "攻击", "curse_blade": "攻击", "power_strike": "攻击",
           "whirlwind": "攻击", "heal": "辅助", "heal_mass": "辅助",
           "toughness": "防御", "meditation": "辅助"}
    EMOJI = {"fireball": "🔥", "heal": "✨", "whirlwind": "🌪️", "thunder_strike": "⚡",
             "power_strike": "💪", "shadow_burst": "🌑", "toughness": "🛡️",
             "meditation": "🧘", "curse_blade": "🔮", "curse": "💀", "heal_mass": "💚"}
    for s in skills_arr:
        params = {}
        for k in ("target", "range", "cooldown", "mp_cost", "range_pattern"):
            if k in s:
                params[k] = s[k]
        out.append(entry(
            iid=s["id"], name=s["name"], description=s.get("desc", ""),
            category=CAT.get(s["id"], "辅助"), icon=EMOJI.get(s["id"], "✨"),
            params=params,
            gameplay={"type": s.get("type", "active"), "effects": s.get("effects", [])},
            tags=["被动"] if s.get("type") == "passive" else [],
        ))
    return out


def migrate_buffs(buff_arr):
    out = []
    EMOJI = {"rage": "😡", "weaken": "🥀", "armor_break": "🔨", "wither": "🍂", "focus": "🎯"}
    for b in buff_arr:
        params = {"duration": b["duration"], "stack": b.get("stack", "replace")}
        if b.get("debuff"):
            params["debuff"] = True
        out.append(entry(
            iid=b["id"], name=b["name"], description=b.get("desc", ""),
            category="减益" if b.get("debuff") else "增益",
            icon=EMOJI.get(b["id"], "✨"),
            params=params,
            gameplay={"modifiers": b.get("modifiers", [])},
            tags=["减益"] if b.get("debuff") else [],
        ))
    return out


def save(name, items):
    path = os.path.join(DB, name)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(items, f, ensure_ascii=False, indent=2)
        f.write("\n")
    return path


def main():
    talents_obj = load("talents.json")
    abils_obj = load("abilities.json")
    skills_arr = load("skills.json")
    buff_arr = load("buffs.json")

    talents = migrate_unlockable_talents(talents_obj)
    class_talents, bindings = migrate_class_abilities(abils_obj)
    talents += class_talents
    skills = migrate_skills(skills_arr)
    buffs = migrate_buffs(buff_arr)

    print("天赋：%d 条（可解锁 %d + 兵种 %d，弓兵两档并入 deadshot）"
          % (len(talents), len(talents) - len(class_talents), len(class_talents)))
    print("技能：%d 条" % len(skills))
    print("Buff：%d 条" % len(buffs))
    for p in (save("talents.json", talents), save("skills.json", skills), save("buffs.json", buffs)):
        print("已写入 " + p)

    with open(BINDINGS_OUT, "w", encoding="utf-8") as f:
        json.dump(bindings, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print("兵种绑定清单 → " + BINDINGS_OUT + "（%d 个职业）" % len(bindings))


if __name__ == "__main__":
    main()

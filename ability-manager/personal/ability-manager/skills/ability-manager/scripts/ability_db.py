#!/usr/bin/env python3
"""ability_db.py — 角色能力配置仓库管理工具（天赋 / 技能 / Buff）。

用法总览：
  python3 ability_db.py init [--db DIR]
  python3 ability_db.py list   <talent|skill|buff> [--db DIR] [--category C] [--status S] [--json]
  python3 ability_db.py get    <talent|skill|buff> <id> [--db DIR] [--json]
  python3 ability_db.py add    <talent|skill|buff> --id ID --name NAME [选项...] [--db DIR]
  python3 ability_db.py update <talent|skill|buff> <id> [选项...] [--db DIR]
  python3 ability_db.py remove <talent|skill|buff> <id> [--db DIR]
  python3 ability_db.py set-icon <talent|skill|buff> <id> <文件路径|URL|emoji> [--db DIR]
  python3 ability_db.py validate [--db DIR] [--json]
  python3 ability_db.py stats [--db DIR] [--json]
  python3 ability_db.py export [--format json|md|csv] [--out PATH] [--db DIR]
  python3 ability_db.py import <file.json> [--overwrite] [--db DIR]

数据仓库默认目录 ./ability-db（可用 --db 或环境变量 ABILITY_DB 覆盖），结构：
  ability-db/
    talents.json   天赋
    skills.json    技能
    buffs.json     Buff（增益 / 减益）
    icons/         图标资源目录（本地图标统一放这里）
"""
import argparse
import datetime
import json
import os
import re
import shutil
import sys

TYPES = {"talent": "talents.json", "skill": "skills.json", "buff": "buffs.json"}
ALIASES = {
    "天赋": "talent", "talent": "talent", "talents": "talent",
    "技能": "skill", "skill": "skill", "skills": "skill",
    "buff": "buff", "buffs": "buff", "增益": "buff", "减益": "buff",
}
TYPE_LABEL = {"talent": "天赋", "skill": "技能", "buff": "Buff"}
STATUS_SET = {"draft", "enabled", "disabled"}
ID_RE = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9_-]*$")

# ---- 枚举清单（唯一权威 = docs/能力配置规范.md；与 AbilityConfig 常量三处同步）----
# 配置调用枚举，清单外枚举名 = 校验错误，绝不静默跳过。
ABILITY_TYPES = {"no_move_atk", "charge", "charge_per_step", "anti_cavalry", "re_action", "bonus_move",
                 "full_hp_skill_dmg", "debuff_bonus", "end_action_heal"}
TRIGGER_FUNCS = {"guard", "followup_damage", "splash_damage", "knockback"}
SKILL_FUNCS = {"damage", "aoe_damage", "heal", "aoe_heal", "apply_buff", "shield", "knockback", "breakthrough"}
PASSIVE_KINDS = {"stat_boost", "mp_regen"}
TARGETS = {"unit_enemy", "unit_ally", "cell_ground", "unit_enemy_cell", "self", "cell_empty"}
STACK_MODES = {"replace", "refresh", "stack"}
MOD_STATS = {"atk", "def", "technique", "move"}
MOD_OPS = {"add", "mul"}
BUFF_TO = {"self", "target", "aoe_victims"}


def project_path_from_res(db, icon):
    """res:// 路径 → 项目根（ability-db 的父目录）下的实际文件路径。"""
    if icon.startswith("res://"):
        return os.path.join(os.path.dirname(db), icon[len("res://"):])
    return None


def fail(msg):
    print(f"错误：{msg}", file=sys.stderr)
    sys.exit(2)


def norm_type(t):
    key = (t or "").strip().lower()
    if key in ALIASES:
        return ALIASES[key]
    fail(f"未知类型 {t!r}，只能是 talent/skill/buff（或 天赋/技能/buff）")


def db_dir(args):
    d = os.path.abspath(getattr(args, "db", None) or os.environ.get("ABILITY_DB") or "./ability-db")
    return d


def type_path(db, t):
    return os.path.join(db, TYPES[t])


def load_items(db, t):
    p = type_path(db, t)
    if not os.path.exists(p):
        return []
    try:
        with open(p, "r", encoding="utf-8") as f:
            data = json.load(f)
    except json.JSONDecodeError as e:
        fail(f"{p} 不是合法 JSON：{e}")
    if not isinstance(data, list):
        fail(f"{p} 顶层必须是数组")
    return data


def save_items(db, t, items):
    os.makedirs(db, exist_ok=True)
    with open(type_path(db, t), "w", encoding="utf-8") as f:
        json.dump(items, f, ensure_ascii=False, indent=2)
        f.write("\n")


def now():
    return datetime.datetime.now().isoformat(timespec="seconds")


def parse_value(s):
    """把 k=v 的 v 尽量解析成 JSON 类型（数字/布尔/数组/对象），失败按字符串。"""
    s = s.strip()
    try:
        return json.loads(s)
    except Exception:
        return s


def is_url(icon):
    return isinstance(icon, str) and icon.startswith(("http://", "https://"))


def is_emoji(icon):
    return isinstance(icon, str) and len(icon) <= 4 and not re.search(r"[./\\]", icon)


def icon_ok(db, icon):
    """返回 (是否有效, 提示)。URL/emoji 恒有效；res:// 映射到项目根；相对路径要求文件存在。"""
    if not icon:
        return False, "未设置"
    if is_url(icon) or is_emoji(icon):
        return True, ""
    p = project_path_from_res(db, icon) or (icon if os.path.isabs(icon) else os.path.join(db, icon))
    if os.path.exists(p):
        return True, ""
    return False, f"图标文件不存在：{icon}"


def find_item(items, iid):
    for i, it in enumerate(items):
        if it.get("id") == iid:
            return i, it
    return None, None


def print_item(it):
    print(f"  [{it.get('id')}] {it.get('name')}  ({TYPE_LABEL.get(it.get('_type'), '')}"
          f"{' · ' + it['rarity'] if it.get('rarity') else ''}"
          f"{' · ' + it['category'] if it.get('category') else ''}"
          f"{' · ' + it['status'] if it.get('status') else ''})")
    if it.get("description"):
        print(f"    描述：{it['description']}")
    print(f"    图标：{it.get('icon') or '（无）'}")
    params = it.get("params", {})
    if params:
        print("    参数：" + "，".join(f"{k}={json.dumps(v, ensure_ascii=False)}" for k, v in params.items()))
    if it.get("tags"):
        print(f"    标签：{', '.join(it['tags'])}")
    print(f"    更新：{it.get('updatedAt', '')}")


# ---------- 子命令 ----------

def cmd_init(args):
    db = db_dir(args)
    os.makedirs(os.path.join(db, "icons"), exist_ok=True)
    for t in TYPES:
        p = type_path(db, t)
        if not os.path.exists(p):
            save_items(db, t, [])
            print(f"已创建 {p}")
        else:
            print(f"已存在，跳过 {p}")
    print(f"数据仓库就绪：{db}（图标目录：{os.path.join(db, 'icons')}）")


def cmd_list(args):
    db = db_dir(args)
    t = norm_type(args.type)
    items = load_items(db, t)
    if args.category:
        items = [it for it in items if it.get("category") == args.category]
    if args.status:
        items = [it for it in items if it.get("status") == args.status]
    if args.json:
        out = [{k: v for k, v in it.items() if not k.startswith("_")} for it in items]
        print(json.dumps(out, ensure_ascii=False, indent=2))
        return
    if not items:
        print(f"{TYPE_LABEL[t]}仓库为空（{db}）。")
        return
    print(f"{TYPE_LABEL[t]}共 {len(items)} 条：")
    for it in items:
        icon = it.get("icon") or ""
        _ok, _note = icon_ok(db, icon)
        flag = "" if (not icon or _ok) else "  ⚠图标缺失"
        print(f"  [{it.get('id')}] {it.get('name')}  {it.get('category', '')}  {it.get('status', '')}  {icon}{flag}")
        if it.get("params"):
            ps = ", ".join(f"{k}={json.dumps(v, ensure_ascii=False)}" for k, v in it["params"].items())
            print(f"      参数：{ps}")


def cmd_get(args):
    db = db_dir(args)
    t = norm_type(args.type)
    _, it = find_item(load_items(db, t), args.id)
    if not it:
        fail(f"找不到 {TYPE_LABEL[t]}：{args.id}")
    it = dict(it)
    it["_type"] = t
    if args.json:
        print(json.dumps({k: v for k, v in it.items() if not k.startswith("_")}, ensure_ascii=False, indent=2))
        return
    print_item(it)
    ok, note = icon_ok(db, it.get("icon", ""))
    if not ok:
        print(f"    ⚠ {note}")


def build_item_from_args(args, existing=None):
    it = dict(existing) if existing else {"params": {}, "tags": [], "status": "draft"}
    for attr, key in [("name", "name"), ("description", "description"), ("category", "category"),
                      ("rarity", "rarity"), ("icon", "icon"), ("status", "status")]:
        v = getattr(args, attr, None)
        if v is not None:
            it[key] = v
    for kv in (args.param or []):
        if "=" not in kv:
            fail(f"--param 需要 key=value 形式：{kv!r}")
        k, v = kv.split("=", 1)
        it.setdefault("params", {})[k.strip()] = parse_value(v)
    if args.remove_param:
        for k in args.remove_param:
            it.get("params", {}).pop(k, None)
    for tg in (args.tag or []):
        it.setdefault("tags", [])
        for one in tg.split(","):
            one = one.strip()
            if one and one not in it["tags"]:
                it["tags"].append(one)
    if args.remove_tag:
        it["tags"] = [x for x in it.get("tags", []) if x not in args.remove_tag]
    it["updatedAt"] = now()
    return it


def cmd_add(args):
    db = db_dir(args)
    t = norm_type(args.type)
    if not args.id or not ID_RE.match(args.id):
        fail(f"id 必须是 {ID_RE.pattern} 形式的短横线命名，如 fireball、warrior-talent-1")
    items = load_items(db, t)
    if find_item(items, args.id)[1]:
        fail(f"{TYPE_LABEL[t]} {args.id} 已存在，用 update 修改")
    it = build_item_from_args(args)
    it["id"] = args.id
    it.setdefault("name", args.id)
    it.setdefault("status", "draft")
    it["createdAt"] = now()
    items.append(it)
    save_items(db, t, items)
    print(f"已新增{TYPE_LABEL[t]} [{args.id}] {it.get('name')}（共 {len(items)} 条）")


def cmd_update(args):
    db = db_dir(args)
    t = norm_type(args.type)
    items = load_items(db, t)
    idx, it = find_item(items, args.id)
    if not it:
        fail(f"找不到 {TYPE_LABEL[t]}：{args.id}")
    if args.status and args.status not in STATUS_SET:
        fail(f"status 只能是 {sorted(STATUS_SET)}")
    items[idx] = build_item_from_args(args, existing=it)
    save_items(db, t, items)
    print(f"已更新{TYPE_LABEL[t]} [{args.id}] {items[idx].get('name')}")


def cmd_remove(args):
    db = db_dir(args)
    t = norm_type(args.type)
    items = load_items(db, t)
    idx, it = find_item(items, args.id)
    if not it:
        fail(f"找不到 {TYPE_LABEL[t]}：{args.id}")
    removed = items.pop(idx)
    save_items(db, t, items)
    print(f"已删除{TYPE_LABEL[t]} [{args.id}] {removed.get('name')}（剩 {len(items)} 条）")


def cmd_set_icon(args):
    db = db_dir(args)
    t = norm_type(args.type)
    items = load_items(db, t)
    idx, it = find_item(items, args.id)
    if not it:
        fail(f"找不到 {TYPE_LABEL[t]}：{args.id}")
    src = args.source
    if os.path.isfile(src):
        icons_dir = os.path.join(db, "icons")
        os.makedirs(icons_dir, exist_ok=True)
        ext = os.path.splitext(src)[1].lower() or ".png"
        dst = os.path.join(icons_dir, f"{args.id}{ext}")
        shutil.copyfile(src, dst)
        it["icon"] = os.path.relpath(dst, db).replace(os.sep, "/")
        print(f"已复制图标到 {it['icon']}")
    else:
        if not (is_url(src) or is_emoji(src)):
            fail(f"图标源既不是存在的文件，也不是 http(s) URL 或 emoji：{src}")
        it["icon"] = src
    it["updatedAt"] = now()
    items[idx] = it
    save_items(db, t, items)
    print(f"已设置 [{args.id}] 图标：{it['icon']}")


def validate_item(db, t, it, seen_ids):
    errs, warns = [], []
    iid = it.get("id", "")
    label = f"{TYPE_LABEL[t]}[{iid or '?'}]"
    if not iid:
        errs.append(f"{label} 缺少 id")
    elif not ID_RE.match(str(iid)):
        errs.append(f"{label} id 不合规（需字母/数字/短横线，如 {ID_RE.pattern}）")
    elif iid in seen_ids:
        errs.append(f"{label} id 重复")
    seen_ids.add(str(iid))
    if not it.get("name"):
        errs.append(f"{label} 缺少 name")
    st = it.get("status")
    if st is not None and st not in STATUS_SET:
        errs.append(f"{label} status 非法：{st}（可选 {sorted(STATUS_SET)}）")
    params = it.get("params", {})
    if not isinstance(params, dict):
        errs.append(f"{label} params 必须是对象")
    else:
        for k, v in params.items():
            if isinstance(v, (dict, list)):
                warns.append(f"{label} 参数 {k} 是嵌套结构，建议保持 number/string/boolean")
    tags = it.get("tags", [])
    if not isinstance(tags, list):
        errs.append(f"{label} tags 必须是数组")
    ok, note = icon_ok(db, it.get("icon", ""))
    if not ok:
        warns.append(f"{label} {note}")

    # ---- gameplay 结构 + 枚举硬校验（清单外枚举 = 错误，不静默跳过；规范 = docs/能力配置规范.md）----
    gp = it.get("gameplay", {})
    if not isinstance(gp, dict):
        errs.append(f"{label} gameplay 必须是对象")
        return errs, warns
    if t == "talent":
        atype = str(gp.get("type", ""))
        if atype and atype not in ABILITY_TYPES:
            errs.append(f"{label} 未知天赋 type '{atype}'（可选 {sorted(ABILITY_TYPES)}）")
        for eff in gp.get("effects", []):
            if isinstance(eff, dict) and str(eff.get("func", "")) not in TRIGGER_FUNCS:
                errs.append(f"{label} 未知触发效果 func '{eff.get('func', '')}'（可选 {sorted(TRIGGER_FUNCS)}）")
        if not atype and not gp.get("effects") and not it.get("description"):
            errs.append(f"{label} 天赋既无 type 也无 effects 也无描述（空条目）")
    elif t == "skill":
        stype = str(gp.get("type", "active"))
        for eff in gp.get("effects", []):
            if not isinstance(eff, dict):
                errs.append(f"{label} effects 含非字典项")
                continue
            if stype == "passive":
                if str(eff.get("kind", "")) not in PASSIVE_KINDS:
                    errs.append(f"{label} 未知被动 kind '{eff.get('kind', '')}'（可选 {sorted(PASSIVE_KINDS)}）")
                continue
            fid = str(eff.get("func", ""))
            if fid not in SKILL_FUNCS:
                errs.append(f"{label} 未注册技能效果 func '{fid}'（可选 {sorted(SKILL_FUNCS)}）")
            elif fid in ("damage", "aoe_damage", "heal", "aoe_heal") \
                    and "power" not in eff and "atk_scale" not in eff and not eff.get("flat_from_caster"):
                # 伤害/治疗量化三选一：power / atk_scale / flat_from_caster（2026-11-08 批次）
                errs.append(f"{label} {fid} 缺伤害量化（power / atk_scale / flat_from_caster 至少其一）")
            elif fid == "apply_buff":
                if "buff" not in eff:
                    errs.append(f"{label} apply_buff 缺参数 buff")
                if str(eff.get("to", "")) not in BUFF_TO:
                    errs.append(f"{label} apply_buff 的 to 必须是 {sorted(BUFF_TO)}")
        if stype == "active" and str(params.get("target", "")) not in TARGETS:
            errs.append(f"{label} 未知 target '{params.get('target', '')}'（可选 {sorted(TARGETS)}）")
    elif t == "buff":
        if int(params.get("duration", 0)) < 1:
            errs.append(f"{label} duration 须 ≥ 1")
        if str(params.get("stack", "replace")) not in STACK_MODES:
            errs.append(f"{label} 未知 stack '{params.get('stack', '')}'（可选 {sorted(STACK_MODES)}）")
        for m in gp.get("modifiers", []):
            if not isinstance(m, dict):
                errs.append(f"{label} modifiers 含非字典项")
                continue
            if str(m.get("stat", "")) not in MOD_STATS:
                errs.append(f"{label} 未知 modifier stat '{m.get('stat', '')}'（可选 {sorted(MOD_STATS)}）")
            if str(m.get("op", "add")) not in MOD_OPS:
                errs.append(f"{label} 未知 modifier op '{m.get('op', '')}'（可选 {sorted(MOD_OPS)}）")
    return errs, warns


def cmd_validate(args):
    db = db_dir(args)
    all_errs, all_warns = [], []
    for t in TYPES:
        seen = set()
        for it in load_items(db, t):
            e, w = validate_item(db, t, it, seen)
            all_errs += e
            all_warns += w
    if args.json:
        print(json.dumps({"errors": all_errs, "warnings": all_warns,
                          "ok": not all_errs}, ensure_ascii=False, indent=2))
    else:
        for w in all_warns:
            print(f"⚠ {w}")
        for e in all_errs:
            print(f"✗ {e}")
        if not all_errs and not all_warns:
            print(f"校验通过：{db} 下天赋/技能/Buff 配置全部合法。")
        elif not all_errs:
            print(f"校验通过（{len(all_warns)} 条警告）。")
        else:
            print(f"校验失败：{len(all_errs)} 个错误，{len(all_warns)} 条警告。")
    sys.exit(1 if all_errs else 0)


def cmd_stats(args):
    db = db_dir(args)
    result = {}
    for t in TYPES:
        items = load_items(db, t)
        cat, status, param_keys, no_icon = {}, {}, {}, 0
        for it in items:
            cat[it.get("category", "（未分类）")] = cat.get(it.get("category", "（未分类）"), 0) + 1
            status[it.get("status", "（未设置）")] = status.get(it.get("status", "（未设置）"), 0) + 1
            for k in (it.get("params") or {}):
                param_keys[k] = param_keys.get(k, 0) + 1
            ok, _ = icon_ok(db, it.get("icon", ""))
            if not ok:
                no_icon += 1
        result[t] = {"total": len(items), "byCategory": cat, "byStatus": status,
                     "paramKeyUsage": dict(sorted(param_keys.items(), key=lambda x: -x[1])),
                     "missingIcon": no_icon}
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    for t, r in result.items():
        print(f"【{TYPE_LABEL[t]}】共 {r['total']} 条；缺图标 {r['missingIcon']} 条")
        if r["byCategory"]:
            print("  分类：" + "，".join(f"{k}×{v}" for k, v in r["byCategory"].items()))
        if r["byStatus"]:
            print("  状态：" + "，".join(f"{k}×{v}" for k, v in r["byStatus"].items()))
        if r["paramKeyUsage"]:
            top = list(r["paramKeyUsage"].items())[:8]
            print("  常用参数：" + "，".join(f"{k}×{v}" for k, v in top))


def cmd_export(args):
    db = db_dir(args)
    data = {}
    for t in TYPES:
        data[TYPES[t][:-5]] = load_items(db, t)
    fmt = args.format
    out = args.out
    if fmt == "json":
        path = out or "ability-db-export.json"
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
        print(f"已导出 JSON：{os.path.abspath(path)}")
    elif fmt == "csv":
        import csv
        written = []
        for t in TYPES:
            items = load_items(db, t)
            keys = ["id", "name", "category", "rarity", "status", "icon", "description", "tags", "params"]
            extra = sorted({k for it in items for k in (it.get("params") or {})})
            path = f"{out + '/' if out else ''}{TYPES[t][:-5]}.csv"
            if out:
                os.makedirs(out, exist_ok=True)
            with open(path, "w", encoding="utf-8-sig", newline="") as f:
                w = csv.writer(f)
                w.writerow(keys + [f"param:{k}" for k in extra])
                for it in items:
                    row = [it.get(k, "") for k in keys]
                    row[keys.index("tags")] = ",".join(it.get("tags", []))
                    row[keys.index("params")] = json.dumps(it.get("params", {}), ensure_ascii=False)
                    for k in extra:
                        v = (it.get("params") or {}).get(k, "")
                        row.append(json.dumps(v, ensure_ascii=False) if isinstance(v, (dict, list)) else v)
                    w.writerow(row)
            written.append(os.path.abspath(path))
        print("已导出 CSV：" + "，".join(written))
    else:  # md
        path = out or "ability-report.md"
        lines = ["# 角色能力配置报告", "", f"导出时间：{now()}", ""]
        for t in TYPES:
            items = load_items(db, t)
            lines.append(f"## {TYPE_LABEL[t]}（{len(items)}）")
            lines.append("")
            if not items:
                lines.append("（空）")
            for it in items:
                icon = it.get("icon") or ""
                ok, note = icon_ok(db, icon)
                icon_txt = icon if ok else f"{icon or '（无）'} ⚠{note}"
                lines.append(f"### {it.get('name')}（`{it.get('id')}`）")
                lines.append("")
                lines.append(f"- 分类：{it.get('category', '')}　稀有度：{it.get('rarity', '')}　状态：{it.get('status', '')}")
                lines.append(f"- 图标：{icon_txt}")
                lines.append(f"- 描述：{it.get('description', '')}")
                params = it.get("params") or {}
                if params:
                    lines.append("- 参数：" + "；".join(f"**{k}** = {json.dumps(v, ensure_ascii=False)}" for k, v in params.items()))
                if it.get("tags"):
                    lines.append(f"- 标签：{', '.join(it['tags'])}")
                lines.append("")
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(lines))
        print(f"已导出 Markdown：{os.path.abspath(path)}")


def cmd_import(args):
    db = db_dir(args)
    with open(args.file, "r", encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, dict):
        fail("导入文件须是导出格式的 JSON 对象（含 talents/skills/buffs 键）")
    total_new, total_updated, errors = 0, 0, []
    for t, fname in TYPES.items():
        items = data.get(fname[:-5]) or data.get(t) or []
        if not items:
            continue
        cur = load_items(db, t)
        for it in items:
            idx, old = find_item(cur, it.get("id", ""))
            if old and not args.overwrite:
                errors.append(f"{TYPE_LABEL[t]} {it.get('id')} 已存在（加 --overwrite 覆盖）")
                continue
            it.setdefault("createdAt", now())
            it["updatedAt"] = now()
            if old:
                cur[idx] = it
                total_updated += 1
            else:
                cur.append(it)
                total_new += 1
        save_items(db, t, cur)
    for e in errors:
        print(f"✗ 跳过：{e}", file=sys.stderr)
    print(f"导入完成：新增 {total_new}，更新 {total_updated}，跳过 {len(errors)}（仓库：{db}）")
    sys.exit(1 if errors and not (total_new or total_updated) else 0)


def main():
    p = argparse.ArgumentParser(description="角色能力配置仓库管理（天赋/技能/Buff）")
    p.add_argument("--db", help="数据仓库目录（默认 ./ability-db 或环境变量 ABILITY_DB）")
    sub = p.add_subparsers(dest="cmd", required=True)

    sp = sub.add_parser("init"); sp.set_defaults(fn=cmd_init)

    sp = sub.add_parser("list"); sp.add_argument("type"); sp.add_argument("--category"); sp.add_argument("--status"); sp.add_argument("--json", action="store_true"); sp.set_defaults(fn=cmd_list)
    sp = sub.add_parser("get"); sp.add_argument("type"); sp.add_argument("id"); sp.add_argument("--json", action="store_true"); sp.set_defaults(fn=cmd_get)

    for name, fn in [("add", cmd_add), ("update", cmd_update)]:
        sp = sub.add_parser(name); sp.add_argument("type")
        if name == "update":
            sp.add_argument("id")
        else:
            sp.add_argument("--id", required=True)
        sp.add_argument("--name"); sp.add_argument("--description"); sp.add_argument("--category")
        sp.add_argument("--rarity"); sp.add_argument("--icon"); sp.add_argument("--status")
        sp.add_argument("--param", action="append", help="key=value，可重复")
        sp.add_argument("--remove-param", action="append")
        sp.add_argument("--tag", action="append", help="标签，可重复或用逗号分隔")
        sp.add_argument("--remove-tag", action="append")
        sp.set_defaults(fn=fn)

    sp = sub.add_parser("remove"); sp.add_argument("type"); sp.add_argument("id"); sp.set_defaults(fn=cmd_remove)
    sp = sub.add_parser("set-icon"); sp.add_argument("type"); sp.add_argument("id"); sp.add_argument("source"); sp.set_defaults(fn=cmd_set_icon)
    sp = sub.add_parser("validate"); sp.add_argument("--json", action="store_true"); sp.set_defaults(fn=cmd_validate)
    sp = sub.add_parser("stats"); sp.add_argument("--json", action="store_true"); sp.set_defaults(fn=cmd_stats)
    sp = sub.add_parser("export"); sp.add_argument("--format", choices=["json", "md", "csv"], default="md"); sp.add_argument("--out"); sp.set_defaults(fn=cmd_export)
    sp = sub.add_parser("import"); sp.add_argument("file"); sp.add_argument("--overwrite", action="store_true"); sp.set_defaults(fn=cmd_import)

    args = p.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()

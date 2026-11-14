# -*- coding: utf-8 -*-
"""描述记号迁移：【攻击…】/【防御】 → 【/攻击…/】/【/防御/】（仅 description 字段）"""
import json, re, sys, io

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8")

BASE = r"D:\game-01\ability-db"
TOKEN_RE = re.compile(r"【(攻击(?:\d+(?:\.\d+)?%|[+-]\d+)?|防御)】")


def migrate_file(path):
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    n = 0
    for entry in data:
        desc = entry.get("description")
        if not isinstance(desc, str):
            continue
        new = TOKEN_RE.sub(lambda m: "【/%s/】" % m.group(1), desc)
        if new != desc:
            entry["description"] = new
            n += 1
            print("  %s: %s" % (entry.get("id", "?"), new))
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    return n


for name in ("skills.json", "buffs.json", "talents.json"):
    print("== %s ==" % name)
    print("  共替换 %d 条" % migrate_file(r"%s\%s" % (BASE, name)))

# -*- coding: utf-8 -*-
"""sync_catalogs.py — 从 data/skills.json / data/classes.json 单向生成 level_editor.html 的
技能/职业目录（阶段 4）。JSON 是唯一真相源；编辑器目录区由本脚本维护，手工改动会被覆盖。

规则：
- 生成区用锚点包裹：
    // >>> CATALOG:skills   （generated from data/skills.json — do not edit）
    ...
    // <<< CATALOG:skills
  首次运行（尚无锚点）时自动把现有的 var SKILL_CATALOG = [...] / var CLASS_CATALOG = [...]
  整段迁移为锚点生成区。
- SKILL 条目字段：id / name / type / mp_cost / center（仅 JSON 有 center 字段时）/ desc。
- desc 策略：**编辑器里已存在同 id 的 desc 一律保留**（手工精修的短说明优先），
  新增 id 才回退用 JSON desc——结构（id/name/type/mp_cost/center）永远以 JSON 为准。
- CLASS 条目字段：id / name。

用法：
  python tools/sync_catalogs.py            # 就地重写（需要变更时）
  python tools/sync_catalogs.py --check    # 只校验：需要变更时退出码 1 并打印差异摘要（进验证循环）

校验项（--check 全跑，非 check 模式同步成功后顺带校验）：
- 编辑器目录与 skills.json/classes.json 的差异（见上）
- 文本 key 红线（批次⓪）：levels/*.json 的 objectives.victory/defeat 若以系统作用域前缀
  （ui./drawer./command./forecast./terrain./objective.）开头，必须在 data/texts.json 有定义——防 key 打错
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKILLS_JSON = ROOT / "data" / "skills.json"
CLASSES_JSON = ROOT / "data" / "classes.json"
TEXTS_JSON = ROOT / "data" / "texts.json"
LEVELS_DIR = ROOT / "levels"
EDITOR = ROOT / "tools" / "level_editor.html"

SKILL_ANCHOR = "skills"
CLASS_ANCHOR = "classes"

TEXT_KEY_PREFIXES = ("ui.", "drawer.", "command.", "forecast.", "terrain.", "objective.")


def load_catalogs():
    skills = json.loads(SKILLS_JSON.read_text(encoding="utf-8"))
    classes = json.loads(CLASSES_JSON.read_text(encoding="utf-8"))
    return skills, classes


def load_text_keys() -> set:
    """texts.json 拍平 key 集（与 text_db.gd 同一口径：scope.key）。"""
    raw = json.loads(TEXTS_JSON.read_text(encoding="utf-8"))
    out = set()
    for scope, body in raw.items():
        if scope == "meta" or not isinstance(body, dict):
            continue
        out.update("%s.%s" % (scope, k) for k in body)
    return out


def check_text_key_refs(text_keys: set) -> list:
    """扫描 levels/*.json 的 objectives.victory/defeat：带系统作用域前缀的值必须在 texts.json 有定义。
    返回坏 key 报告列表（空 = 通过）。"""
    reports = []
    for lv in sorted(LEVELS_DIR.glob("*.json")):
        doc = json.loads(lv.read_text(encoding="utf-8"))
        obj = doc.get("objectives", {})
        if not isinstance(obj, dict):
            continue
        for field in ("victory", "defeat"):
            value = obj.get(field, "")
            if isinstance(value, str) and value.startswith(TEXT_KEY_PREFIXES) and value not in text_keys:
                reports.append("%s objectives.%s → %s（texts.json 未定义）" % (lv.name, field, value))
    return reports


def js_str(value: str) -> str:
    """JSON 字符串语法是 JS 字符串语法的子集，直接用 json.dumps 输出最安全。"""
    return json.dumps(value, ensure_ascii=False)


def existing_descs(html: str, var_name: str) -> dict:
    """从编辑器现有目录里收集 id -> desc（保留手工精修短说明用）。"""
    m = re.search(r"var %s = \[(.*?)\];" % var_name, html, re.S)
    out = {}
    if not m:
        return out
    for entry in re.finditer(r"\{\s*id:\s*\"([^\"]+)\"(.*?)\}", m.group(1), re.S):
        sid, body = entry.group(1), entry.group(2)
        dm = re.search(r"desc:\s*\"((?:[^\"\\]|\\.)*)\"", body)
        if dm:
            out[sid] = json.loads('"%s"' % dm.group(1))  # 反转义
    return out


def gen_skills(skills: list, desc_keep: dict) -> str:
    lines = []
    for s in skills:
        sid = s["id"]
        fields = [
            "id: %s" % js_str(sid),
            "name: %s" % js_str(s["name"]),
            "type: %s" % js_str(s.get("type", "active")),
            "mp_cost: %d" % int(s.get("mp_cost", 0)),
        ]
        if "center" in s:
            fields.append("center: %s" % js_str(str(s["center"])))
        desc = desc_keep.get(sid, s.get("desc", ""))
        fields.append("desc: %s" % js_str(desc))
        lines.append("    { %s }" % ", ".join(fields))
    return "  var SKILL_CATALOG = [\n%s\n  ];" % ",\n".join(lines)


def gen_classes(classes: list) -> str:
    lines = [
        "    { id: %s, name: %s }" % (js_str(c["id"]), js_str(c["name"]))
        for c in classes
    ]
    return "  var CLASS_CATALOG = [\n%s\n  ];" % ",\n".join(lines)


def replace_block(html: str, var_name: str, anchor: str, generated: str):
    """锚点区内替换；无锚点时把现有 var 声明整段迁移为锚点生成区。
    返回 (新 html, 是否实际变更)——锚点已存在且内容一致时不算变更（保证 --check 幂等）。"""
    anchor_re = re.compile(
        r"[ \t]*// >>> CATALOG:%s[^\n]*\n.*?[ \t]*// <<< CATALOG:%s" % (anchor, anchor), re.S)
    block = ("  // >>> CATALOG:%s (generated from data/%s.json — do not edit)\n"
             "%s\n"
             "  // <<< CATALOG:%s" % (anchor, anchor, generated, anchor))
    m = anchor_re.search(html)
    if m:
        if m.group(0) == block:
            return html, False
        return anchor_re.subn(lambda _m: block, html)[0], True
    legacy_re = re.compile(r"[ \t]*var %s = \[.*?\];" % var_name, re.S)
    if legacy_re.search(html):
        return legacy_re.subn(lambda _m: block, html)[0], True
    raise SystemExit("level_editor.html 中找不到 %s 的锚点区或现有 var %s 声明" % (anchor, var_name))


def main() -> int:
    check = "--check" in sys.argv
    skills, classes = load_catalogs()
    html = EDITOR.read_text(encoding="utf-8")

    skill_desc_keep = existing_descs(html, "SKILL_CATALOG")
    html, n1 = replace_block(html, "SKILL_CATALOG", SKILL_ANCHOR, gen_skills(skills, skill_desc_keep))
    html, n2 = replace_block(html, "CLASS_CATALOG", CLASS_ANCHOR, gen_classes(classes))

    # 文本 key 红线（批次⓪）：关卡 objectives 引用的系统 key 必须在 texts.json 有定义
    bad_refs = check_text_key_refs(load_text_keys())
    for r in bad_refs:
        print("sync_catalogs: 坏文本 key —— " + r)

    if n1 + n2 == 0:
        print("sync_catalogs: 目录已是最新（skills=%d, classes=%d）" % (len(skills), len(classes)))
    elif check:
        print("sync_catalogs: 需要同步（skills=%d, classes=%d）——运行 python tools/sync_catalogs.py 重写"
              % (len(skills), len(classes)))
        return 1
    else:
        EDITOR.write_text(html, encoding="utf-8")
        print("sync_catalogs: 已重写 %s（skills=%d, classes=%d）" % (EDITOR.name, len(skills), len(classes)))

    if bad_refs:
        print("sync_catalogs: 文本 key 校验失败 %d 处" % len(bad_refs))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

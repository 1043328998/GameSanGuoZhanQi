# -*- coding: utf-8 -*-
"""sync_catalogs.py — 从 ability-db/skills.json / data/classes.json 单向生成 level_editor.html 的
技能/职业目录（阶段 4）；并做关卡配置红线校验（文本 key / 场景引用 / 单位场景下标）。
JSON 是唯一真相源；编辑器目录区由本脚本维护，手工改动会被覆盖。

规则：
- 生成区用锚点包裹：
    // >>> CATALOG:skills   （generated from ability-db/skills.json — do not edit）
    ...
    // <<< CATALOG:skills
  首次运行（尚无锚点）时自动把现有的 var SKILL_CATALOG = [...] / var CLASS_CATALOG = [...]
  整段迁移为锚点生成区。
- SKILL 条目字段：id / name / type（gameplay.type）/ mp_cost（params.mp_cost）/ desc。
- desc 策略：**编辑器里已存在同 id 的 desc 一律保留**（手工精修的短说明优先），
  新增 id 才回退用 ability-db 的 description——结构（id/name/type/mp_cost）永远以 JSON 为准。
- CLASS 条目字段：id / name。

用法：
  python tools/sync_catalogs.py            # 就地重写（需要变更时）
  python tools/sync_catalogs.py --check    # 只校验：需要变更时退出码 1 并打印差异摘要（进验证循环）

校验项（--check 全跑，非 check 模式同步成功后顺带校验）：
- 编辑器目录与 ability-db/skills.json、data/classes.json 的差异（见上）
- 文本 key 红线（批次⓪）：data/levels/*.json 的 objectives.victory/defeat 若以系统作用域前缀
  （ui./drawer./command./forecast./terrain./objective.）开头，必须在 data/texts.json 有定义——防 key 打错
- 场景引用红线（分层 2026-11-15）：分离格式关卡的 scenes[] 每个路径必须存在（assets/scenes/）；
  units[].scene 下标不得越界（缺省 0 = 首场；旧内联格式无 scenes 段不查）
- 法线图配对红线（HD2D M2 2026-12-07）：hd2d.json.enabled=true 且 layers.<cat>=true 时，
  assets/<cat>/ 每张源图必须按 NormalMap 契约有配对法线图；缺图报错并提示跑 gen_normals_batch.py。
  契约口径由 hd2d_contract 共享模块经 Godot --emit-contract 自检，漂移即报错。
"""
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from hd2d_contract import (normal_path_for, verify_contract, load_hd2d_config,
                           res_to_path, find_godot)

ROOT = Path(__file__).resolve().parent.parent
SKILLS_JSON = ROOT / "ability-db" / "skills.json"       # 2026-11 单源改造后技能真源（params+gameplay 分层）
CLASSES_JSON = ROOT / "data" / "classes.json"
TEXTS_JSON = ROOT / "data" / "texts.json"
LEVELS_DIR = ROOT / "data" / "levels"                   # 分层后关卡配置归 data/levels/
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
    """扫描 data/levels/*.json 的 objectives.victory/defeat：带系统作用域前缀的值必须在 texts.json 有定义。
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


def check_scene_refs() -> list:
    """场景引用红线：分离格式关卡的 scenes[] 路径必须存在；units[].scene 下标不得越界。
    旧内联格式（无 scenes 段）不查。返回报告列表（空 = 通过）。"""
    reports = []
    for lv in sorted(LEVELS_DIR.glob("*.json")):
        doc = json.loads(lv.read_text(encoding="utf-8"))
        scenes = doc.get("scenes")
        if not isinstance(scenes, list) or not scenes:
            continue  # 旧内联格式或尚无场景：编辑保存时伴随落盘，不拦截
        for i, p in enumerate(scenes):
            if not (ROOT / str(p).removeprefix("res://")).is_file():
                reports.append("%s scenes[%d] → %s（场景文件不存在）" % (lv.name, i, p))
        n = len(scenes)
        for u in doc.get("units", []):
            if not isinstance(u, dict):
                continue
            idx = u.get("scene", 0)
            if not isinstance(idx, int) or isinstance(idx, bool) or not (0 <= idx < n):
                reports.append("%s 单位 %s scene=%r 越界（合法 0~%d）" % (
                    lv.name, u.get("character", u.get("name", "?")), idx, n - 1))
    return reports


def check_normal_map_pairing() -> list:
    """HD2D M2 红线：启用的类别里，每张源图必须有配对法线图。
    只在 hd2d.json.enabled=true 且 layers.<cat>=true 的类别上检查（与运行时一致）。
    计数只算启用类别，避免关光照时误报。返回报告列表（空=通过）。"""
    cfg = load_hd2d_config()
    if not cfg["enabled"]:
        return []
    enabled_cats = [c for c in ("maps", "tiles", "characters")
                    if cfg["layers"].get(c) is True]
    if not enabled_cats:
        return []
    # 契约口径自检：漂移即报（唯一真相源 = GDScript NormalMap.path_for）
    ok, msg = verify_contract()
    if not ok:
        return ["命名契约口径自检失败：" + msg]
    reports = []
    total = 0
    for cat in enabled_cats:
        base = ROOT / "assets" / cat
        if not base.is_dir():
            continue
        for p in sorted(base.rglob("*")):
            if not p.is_file() or p.suffix.lower() not in (".png", ".jpg", ".jpeg"):
                continue
            src = "res://" + p.relative_to(ROOT).as_posix()
            normal = normal_path_for(src)
            total += 1
            if not normal or not res_to_path(normal).is_file():
                reports.append("%s 缺法线图 → %s（跑 python tools/gen_normals_batch.py）" % (src, normal))
    print("sync_catalogs: 法线配对检查 %d 张（启用类别 %s）" % (total, ",".join(enabled_cats)))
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
        gameplay = s.get("gameplay", {}) if isinstance(s.get("gameplay"), dict) else {}
        params = s.get("params", {}) if isinstance(s.get("params"), dict) else {}
        fields = [
            "id: %s" % js_str(sid),
            "name: %s" % js_str(s["name"]),
            "type: %s" % js_str(str(gameplay.get("type", "active"))),
            "mp_cost: %d" % int(params.get("mp_cost", 0)),
        ]
        if "center" in s:
            fields.append("center: %s" % js_str(str(s["center"])))
        desc = desc_keep.get(sid, s.get("description", ""))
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
    block = ("  // >>> CATALOG:%s (generated from %s — do not edit)\n"
             "%s\n"
             "  // <<< CATALOG:%s" % (anchor, "ability-db/skills.json" if anchor == "skills" else "data/classes.json", generated, anchor))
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

    # 红线校验：文本 key 引用 + 场景引用/下标
    bad_refs = check_text_key_refs(load_text_keys())
    for r in bad_refs:
        print("sync_catalogs: 坏文本 key —— " + r)
    bad_scenes = check_scene_refs()
    for r in bad_scenes:
        print("sync_catalogs: 场景引用 —— " + r)
    bad_normals = check_normal_map_pairing()
    for r in bad_normals:
        print("sync_catalogs: 法线图配对 —— " + r)

    if n1 + n2 == 0:
        print("sync_catalogs: 目录已是最新（skills=%d, classes=%d）" % (len(skills), len(classes)))
    elif check:
        print("sync_catalogs: 需要同步（skills=%d, classes=%d）——运行 python tools/sync_catalogs.py 重写"
              % (len(skills), len(classes)))
        return 1
    else:
        EDITOR.write_text(html, encoding="utf-8")
        print("sync_catalogs: 已重写 %s（skills=%d, classes=%d）" % (EDITOR.name, len(skills), len(classes)))

    if bad_refs or bad_scenes or bad_normals:
        print("sync_catalogs: 红线校验失败 %d 处" % (
            len(bad_refs) + len(bad_scenes) + len(bad_normals)))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
